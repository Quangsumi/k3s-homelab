"""Run the reviewed host and Kubernetes Fluent Bit gateway rollout."""

import json
from pathlib import Path
import subprocess
import sys
import time

import yaml


ANSIBLE = Path(__file__).resolve().parents[2]
REPO = ANSIBLE.parent
NAMESPACE = "monitoring"
DAEMONSET = "fluent-bit"
SELECTOR = "app.kubernetes.io/name=fluent-bit"
GATEWAY_HOST = "otel.tantrum.lab"


def output(*args, cwd=REPO):
    return subprocess.check_output(args, cwd=cwd, text=True)


def kube_json(*args):
    return json.loads(output("kubectl", "--request-timeout=15s", "-n", NAMESPACE, *args, "-o", "json"))


def gateway_name(spec):
    container = next(item for item in spec["containers"] if item["name"] == DAEMONSET)
    return next(
        entry["configMapRef"]["name"]
        for entry in container["envFrom"]
        if entry.get("configMapRef", {}).get("name", "").startswith("fluent-bit-gateway-")
    )


def profile(spec, node):
    config = next(v["configMap"] for v in spec["volumes"] if v["name"] == "config")
    return config["name"], next(item["key"] for item in config["items"] if item["path"] == f"{node}.conf")


def collectors(owner_uid):
    return [
        pod for pod in kube_json("get", "pods", "-l", SELECTOR)["items"]
        if any(ref["uid"] == owner_uid for ref in pod["metadata"].get("ownerReferences", []))
        and not pod["metadata"].get("deletionTimestamp")
    ]


def ready(pod):
    return any(c["type"] == "Ready" and c["status"] == "True" for c in pod["status"].get("conditions", []))


def verify_profiles(pods, desired, config_maps):
    live_config_maps = {}
    for pod in pods:
        node = pod["spec"]["nodeName"]
        old_name, old_key = profile(pod["spec"], node)
        new_name, new_key = profile(desired, node)
        if old_name not in live_config_maps:
            live_config_maps[old_name] = kube_json("get", "configmap", old_name)["data"]
        if live_config_maps[old_name][old_key] != config_maps[new_name][new_key]:
            raise RuntimeError(f"{node} has a pending profile change. Review it before rolling out DNS.")


def wait_for_collector(node, owner_uid, gateway):
    deadline = time.monotonic() + 420
    while time.monotonic() < deadline:
        for pod in collectors(owner_uid):
            if pod["spec"]["nodeName"] == node and gateway_name(pod["spec"]) == gateway and ready(pod):
                return
        time.sleep(5)
    raise RuntimeError(f"{node}: the replacement collector did not become Ready. Rollout stopped.")


def main():
    revision = output("git", "rev-parse", "HEAD").strip()
    manifests = list(yaml.safe_load_all(output("argocd", "app", "manifests", NAMESPACE, "--revision", revision)))
    ds = next(doc for doc in manifests if doc and doc["kind"] == "DaemonSet" and doc["metadata"]["name"] == DAEMONSET)
    desired = ds["spec"]["template"]["spec"]
    config_maps = {doc["metadata"]["name"]: doc["data"] for doc in manifests if doc and doc["kind"] == "ConfigMap"}
    gateway = gateway_name(desired)
    if config_maps[gateway]["OTEL_GATEWAY_HOST"] != GATEWAY_HOST:
        raise RuntimeError("The checked-out revision does not contain the reviewed DNS gateway.")

    live = kube_json("get", "daemonset", DAEMONSET)
    uid = live["metadata"]["uid"]
    pods = collectors(uid)
    if not pods or len(pods) != live["status"]["desiredNumberScheduled"] or not all(map(ready, pods)):
        raise RuntimeError("The current collectors must all be Ready before starting the rollout.")
    if any(item["spec"]["updateStrategy"]["type"] != "OnDelete" for item in (ds, live)):
        raise RuntimeError("Expected the Fluent Bit DaemonSet to use OnDelete.")
    verify_profiles(pods, desired, config_maps)

    subprocess.run(
        [
            "ansible-playbook", "playbooks/fluent-bit/gateway.yml", "--limit", "linux_vms:proxmox_hosts",
            "-e", "@secrets/vault.yml", "-e", "@secrets/logging-vault.yml", "--ask-vault-pass",
        ],
        cwd=ANSIBLE, check=True,
    )
    profile_configs = {
        profile(desired, pod["spec"]["nodeName"])[0] for pod in pods
    }
    resources = [f"apps:DaemonSet:{NAMESPACE}/{DAEMONSET}"] + [
        f":ConfigMap:{NAMESPACE}/{name}" for name in sorted(profile_configs | {gateway})
    ]
    resource_args = [arg for resource in resources for arg in ("--resource", resource)]
    subprocess.run(
        ["argocd", "app", "sync", NAMESPACE, "--revision", revision, *resource_args, "--timeout", "120"],
        cwd=REPO, check=True,
    )

    for previous in sorted(pods, key=lambda pod: pod["spec"]["nodeName"]):
        node = previous["spec"]["nodeName"]
        live = kube_json("get", "daemonset", DAEMONSET)
        if live["metadata"]["uid"] != uid or gateway_name(live["spec"]["template"]["spec"]) != gateway:
            raise RuntimeError("The live DaemonSet changed during the rollout.")
        current = [pod for pod in collectors(uid) if pod["spec"]["nodeName"] == node]
        if len(current) != 1 or not ready(current[0]):
            raise RuntimeError(f"{node}: expected one Ready collector.")
        if gateway_name(current[0]["spec"]) != gateway:
            subprocess.run(
                ["kubectl", "-n", NAMESPACE, "delete", "pod", current[0]["metadata"]["name"], "--timeout=120s"],
                cwd=REPO, check=True,
            )
        wait_for_collector(node, uid, gateway)
        print(f"{node}: collector Ready with {GATEWAY_HOST}", flush=True)


if __name__ == "__main__":
    try:
        main()
    except (RuntimeError, subprocess.CalledProcessError) as error:
        sys.exit(str(error))
