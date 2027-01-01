# OpenTelemetry Gateway: OPNsense NetFlow Pipeline Reference

A practical reference for reading, understanding, and debugging the OpenTelemetry Collector (`otel-gateway` on `tantrum`, `192.168.50.66`) using the OPNsense (`blip`) NetFlow pipeline as a concrete end-to-end example.

---

## 1. Pipeline Mental Model

An OpenTelemetry Collector config has five top-level sections:

| Section | Role |
| --- | --- |
| `receivers` | Listen on a port/protocol and **decode** incoming wire data (NetFlow binary, RFC5424 syslog, OTLP, etc.) into the standard in-memory **OTel Data Model** (`LogRecord`, `Metric`, or `Span`). |
| `processors` | Filter, enrich, rename, or batch telemetry in-memory before export. |
| `connectors` | Bridge **two pipelines**—acting as an **exporter** at the end of Pipeline A and a **receiver** at the start of Pipeline B (commonly used to derive metrics from logs). |
| `exporters` | Push or expose processed telemetry to backends (Loki, Prometheus, Jaeger, or `debug` stdout). |
| `service.pipelines` | Wire receivers → processors → exporters into active data flows. |

### OPNsense NetFlow Data Flow

```text
Blip (OPNsense, 192.168.50.1)
  │  Unencrypted UDP/2055 (NetFlow v5, 30 flows/packet)
  ▼
netflow/opnsense (receiver)
  │  Decodes binary NetFlow v5 -> OTel LogRecords (Body: Empty, ~40 attributes)
  ▼
[logs/opnsense_netflow pipeline]
  ├── 1. memory_limiter                   (OOM safety valve)
  ├── 2. filter/opnsense_netflow          (drops Blip <-> Tantrum 2055/5140 self-telemetry)
  ├── 3. transform/opnsense_enrich        (adds bounded VLAN, host, proto, port_bucket labels)
  └── 4. transform/opnsense_netflow_format (sets resource attrs, builds Body, keep_keys cleanup)
        │
        ├──► otlp_http/loki_opnsense            ──► Loki (searchable per-flow logs)
        └──► signal_to_metrics/opnsense_netflow ──► (metrics pipeline) ──► Prometheus (bandwidth graphs)
```

---

## 2. Config Syntax & Naming Conventions (Quick Reference)

### Component Naming: `<type>/<name>`

Every component key in OTel Collector YAML follows `<built-in-type>/<arbitrary-name>`:

- **Before the `/` = Built-in component type (strict, fixed syntax).** Tells the collector which plugin to load.
- **After the `/` = Arbitrary instance label.** Lets you define multiple instances of the same component type with different configs. You can omit `/<name>` if you only need one instance (e.g., `memory_limiter`).

| Config Key | Built-in Type (Fixed) | Instance Label (Arbitrary) | Purpose |
| --- | --- | --- | --- |
| `netflow/opnsense` | `netflow` receiver | `opnsense` | Listens on UDP `2055`, decodes NetFlow/IPFIX |
| `syslog/opnsense` | `syslog` receiver | `opnsense` | Listens on UDP `5140`, parses RFC5424 syslog |
| `memory_limiter` | `memory_limiter` processor | *(none)* | Prevents container OOM crashes |
| `filter/opnsense_netflow` | `filter` processor | `opnsense_netflow` | **Drops** records matching any listed condition |
| `transform/opnsense_enrich` | `transform` processor | `opnsense_enrich` | **Mutates** records in-place (enrichment) |
| `transform/opnsense_netflow_format` | `transform` processor | `opnsense_netflow_format` | **Mutates** records in-place (formatting + cleanup) |
| `signal_to_metrics/opnsense_netflow` | `signal_to_metrics` connector | `opnsense_netflow` | Aggregates log attributes into Prometheus counters |
| `otlp_http/loki_opnsense` | `otlp_http` exporter | `loki_opnsense` | Pushes OTLP logs over HTTP to Loki |
| `logs/opnsense_netflow` | `logs` pipeline signal (`logs`, `metrics`, `traces`) | `opnsense_netflow` | Wires the NetFlow log pipeline |

### OTTL (OpenTelemetry Transformation Language) Cheat Sheet

Statements inside `filter` and `transform` processors use **OTTL**:

| Element | Syntax / Example | What It Does |
| --- | --- | --- |
| **Context** | `context: log` | Sets what object statements iterate over (`log`, `resource`, `metric`, `span`). |
| **Paths** | `resource.attributes["host.name"]`<br>`log.attributes["src_ip"]`<br>`log.body` | Read/write locations inside the OTel `LogRecord` hierarchy. `resource.attributes` are shared across a batch (and become indexed stream labels in Loki); `log.attributes` are per-record fields. |
| **Editors** (mutate) | `set(target, value)`<br>`keep_keys(map, ["a", "b"])` | Modify the telemetry in-place. `keep_keys` deletes every key in the map **not** in the allowlist. |
| **Converters** (compute) | `IsMatch(str, regex)`<br>`Concat([a, b], "")`<br>`String(x)`, `Int(x)` | Pure functions that evaluate and return a value (regex match, string join, type cast). |
| **Condition** | `... where <boolean expr>` | Executes the editor only when the condition is true. |
| **Error handling** | `error_mode: ignore` | If a field is missing (`nil`) on an unexpected packet, skip that statement instead of dropping the whole batch. |
| **YAML regex escaping** | `"^192\\.168\\.20\\."` | Inside double-quoted YAML strings, `\\` becomes a single `\` when passed to OTTL regex. |

### Common Pattern: Default-Then-Override (Bounded Labels)

In `transform/opnsense_enrich`, every label block sets a default first and then overrides it top-to-bottom:

```yaml
- set(log.attributes["src_vlan"], "wan")
- set(log.attributes["src_vlan"], "vlan40-admin") where IsMatch(log.attributes["source.address"], "^192\\.168\\.40\\.")
# ...
```

**Why collapse raw IPs and ports into bounded buckets (`src_vlan`, `src_host`, `port_bucket`)?**  
Because `signal_to_metrics/opnsense_netflow` exports these attributes as **Prometheus metric labels**. Putting unbounded values (like public internet IPs or ephemeral client ports like `53305`) into Prometheus labels creates millions of time series (**cardinality explosion**) and exhausts Prometheus RAM.

**Return-traffic `port_bucket` fallback:**  
`port_bucket` checks `destination.port` first (e.g., `443` → `https-443`). For reply packets heading back to ephemeral client ports (`destination.port >= 32768`), it falls back to `source.port` (e.g., `140.82.113.21:443 -> 192.168.40.196:53305` still maps to `https-443` instead of `other`).

---

## 3. Data Structure at Every Step (Real Homelab Walkthrough)

Below is an actual flow captured on `tantrum` (`rpivn` `192.168.40.102:39444` → `k3s-traefik` `192.168.31.10:443`, TCP, `95609` bytes, `1325` packets) traced from raw UDP wire bytes to Loki and Prometheus.

### Step 0: On the Wire (Binary NetFlow v5 over UDP/2055)

Blip sends **NetFlow v5** packets over plain UDP (`192.168.50.1 -> 192.168.50.66:2055`, DNAT'd by Docker to `otel-gateway` at `172.18.0.5:2055`). Each 1,464-byte UDP payload packs **30 flow records** (`pdu 1/30` through `pdu 30/30`):

```text
Cisco NetFlow/IPFIX
  Version: 5
  Count: 30
  FlowSequence: 8670717
  pdu 1/30:
    SrcAddr: 192.168.40.102    SrcPort: 39385
    DstAddr: 192.168.40.1      DstPort: 53
    NextHop: 192.168.30.21     Protocol: UDP (17)
    InputInt: 4                OutputInt: 11
    Packets: 1                 Octets: 61
    TCP Flags: 0x00            IP ToS: 0x00
    SrcAS: 0   DstAS: 0        SrcMask: 24   DstMask: 32
```

### Step 1: Raw OTel `LogRecord` (Right Out of `netflow/opnsense`)

The `netflow` receiver (`goflow2`) decodes each PDU into an OTel `LogRecord` using a unified schema shared across NetFlow v5/v9/IPFIX/sFlow. Because NetFlow v5 does not carry MACs, VLAN IDs, or IPv6 labels, ~25 attributes are emitted as zeroed placeholders, `Resource attributes` is empty, and `Body` is `Empty()`:

```text
Resource attributes: (empty)
InstrumentationScope: otelcol/netflowreceiver
LogRecord #29
  ObservedTimestamp: 2026-12-30 18:24:51.539430152 +0000 UTC
  Timestamp:         2026-12-30 18:23:35.818772605 +0000 UTC
  Body: Empty()
  Attributes:
     -> source.address: Str(192.168.40.102)
     -> source.port: Int(39444)
     -> destination.address: Str(192.168.31.10)
     -> destination.port: Int(443)
     -> network.transport: Str(tcp)
     -> network.type: Str(ipv4)
     -> flow.io.bytes: Int(95609)
     -> flow.io.packets: Int(1325)
     -> flow.type: Str(netflow_v5)
     -> flow.tcp_flags: Int(26)
     -> flow.in_if: Int(4)
     -> flow.out_if: Int(3)
     -> flow.sampler_address: Str(192.168.50.1)
     -> flow.sequence_num: Int(8718417)
     -> flow.next_hop: Str(192.168.30.21)
     -> flow.src_net: Int(24)
     -> flow.dst_net: Int(32)
     -> flow.src_mac: Str(00:00:00:00:00:00)     # zeroed placeholder
     -> flow.dst_mac: Str(00:00:00:00:00:00)     # zeroed placeholder
     -> flow.src_vlan: Int(0)                    # zeroed placeholder
     -> flow.dst_vlan: Int(0)                    # zeroed placeholder
     -> (... ~20 more zeroed flow.* fields ...)
```

### Step 2: `filter/opnsense_netflow`

Drops any flow where `192.168.50.66` (`tantrum`) is communicating on port `2055` (NetFlow) or `5140` (Syslog). This prevents a monitoring feedback loop where Blip reports the NetFlow stream itself as new NetFlow traffic. Our sample flow (`192.168.40.102 -> 192.168.31.10:443`) passes through.

### Step 3: `transform/opnsense_enrich`

Adds 6 bounded attributes derived from the raw semantic attributes:
- `proto`: `"tcp"`
- `src_vlan`: `"vlan40-admin"` (from `^192\.168\.40\.`)
- `dst_vlan`: `"k3s-bgp-vip"` (from `^192\.168\.31\.`)
- `src_host`: `"rpivn"` (from `192.168.40.102`)
- `dst_host`: `"k3s-traefik"` (from `192.168.31.10`)
- `port_bucket`: `"https-443"` (from `destination.port == 443`)

### Step 4: `transform/opnsense_netflow_format`

1. Populates `resource.attributes` (`service.name`, `host.name`, `host.type`).
2. Copies verbose dotted keys (`source.address`, `flow.io.bytes`) to short snake_case keys (`src_ip`, `bytes`).
3. Builds a human-readable `log.body` using `Concat(...)`.
4. Runs `keep_keys(log.attributes, [...])` to drop all ~25 unused/zeroed `flow.*` fields and pre-rename keys.

Resulting OTel `LogRecord`:

```text
Resource attributes:
     -> service.name: Str(opnsense-netflow)
     -> host.name: Str(blip)
     -> host.type: Str(firewall)
LogRecord #29
  Body: Str(192.168.40.102:39444 -> 192.168.31.10:443 tcp 95609B/1325p (vlan40-admin -> k3s-bgp-vip))
  Attributes:
     -> proto: Str(tcp)
     -> src_vlan: Str(vlan40-admin)
     -> dst_vlan: Str(k3s-bgp-vip)
     -> src_host: Str(rpivn)
     -> dst_host: Str(k3s-traefik)
     -> port_bucket: Str(https-443)
     -> src_ip: Str(192.168.40.102)
     -> src_port: Int(39444)
     -> dst_ip: Str(192.168.31.10)
     -> dst_port: Int(443)
     -> ip_version: Str(ipv4)
     -> bytes: Int(95609)
     -> packets: Int(1325)
     -> in_if: Int(4)
     -> out_if: Int(3)
     -> tcp_flags: Int(26)
     -> flow_type: Str(netflow_v5)
```

### Step 5: Fan-Out to Exporters (Loki + Prometheus via Connector)

- **`otlp_http/loki_opnsense`**: Loki's OTLP endpoint maps the three OTel pieces cleanly:
  - `log.body` → **`line`** (the log message)
  - `resource.attributes` → **`Indexed labels`** (with `.` converted to `_`: `service_name`, `host_name`, `host_type`)
  - `log.attributes` (+ `InstrumentationScope`) → **`Structured metadata`** (queryable without exploding Loki stream index cardinality)

  Real record inspected in **Grafana Explore** (`{service_name="opnsense-netflow"}`):

  ```json
  {
    "line": "192.168.40.102:37930 -> 192.168.70.164:443 tcp 2345B/8p (vlan40-admin -> vlan70-shared)",
    "labels": {
      "Indexed labels": {
        "host_name": "blip",
        "host_type": "firewall",
        "service_name": "opnsense-netflow"
      },
      "Structured metadata": {
        "bytes": "2345",
        "detected_level": "unknown",
        "dst_host": "fusion",
        "dst_ip": "192.168.70.164",
        "dst_port": "443",
        "dst_vlan": "vlan70-shared",
        "flow_type": "netflow_v5",
        "in_if": "4",
        "ip_version": "ipv4",
        "observed_timestamp": "1798653540777061414",
        "out_if": "7",
        "packets": "8",
        "port_bucket": "https-443",
        "proto": "tcp",
        "receiver": "netflow",
        "scope_name": "otelcol/netflowreceiver",
        "src_host": "rpivn",
        "src_ip": "192.168.40.102",
        "src_port": "37930",
        "src_vlan": "vlan40-admin",
        "tcp_flags": "30"
      }
    }
  }
  ```

- **`signal_to_metrics/opnsense_netflow`**: Reads `Int(log.attributes["bytes"])` and `Int(log.attributes["packets"])` and increments three monotonic counters exposed to Prometheus:
  - `opnsense.netflow.bytes` (labels: `src_vlan`, `dst_vlan`, `src_host`, `dst_host`, `proto`) += `95609`
  - `opnsense.netflow.packets` (labels: `src_vlan`, `dst_vlan`, `src_host`, `dst_host`, `proto`) += `1325`
  - `opnsense.netflow.port.bytes` (labels: `src_vlan`, `dst_vlan`, `port_bucket`, `proto`) += `95609`

### Field Mapping Summary (Wire → Receiver → Final)

| Wireshark (NetFlow v5) | Raw `netflow` Receiver Attribute | Final Loki Attribute |
| --- | --- | --- |
| `SrcAddr` / `SrcPort` | `source.address` / `source.port` | `src_ip` / `src_port` (+ `src_vlan`, `src_host`) |
| `DstAddr` / `DstPort` | `destination.address` / `destination.port` | `dst_ip` / `dst_port` (+ `dst_vlan`, `dst_host`, `port_bucket`) |
| `Protocol` | `network.transport` | `proto` |
| *(IPv4 header)* | `network.type` | `ip_version` |
| `Octets` / `Packets` | `flow.io.bytes` / `flow.io.packets` | `bytes` / `packets` |
| `InputInt` / `OutputInt` | `flow.in_if` / `flow.out_if` | `in_if` / `out_if` |
| `TCP Flags` | `flow.tcp_flags` | `tcp_flags` |
| `Version: 5` | `flow.type` (`netflow_v5`) | `flow_type` |
| `NextHop`, `SrcAS`, `DstAS`, `SrcMask`, `DstMask`, `IP ToS`, `FlowSequence`, zeroed `flow.*` | `flow.next_hop`, `flow.src_as`, `flow.src_mac`, `flow.src_vlan`, … | **Dropped by `keep_keys(...)`** |

---

## 4. How to Debug & Inspect Live Data

### Why Not `mitmproxy1` (`192.168.44.44`)?

`mitmproxy` is an **HTTP/HTTPS (TLS) proxy** built to decrypt web/API traffic. NetFlow (`UDP/2055`) and Syslog (`UDP/5140`) from Blip → Tantrum are **unencrypted UDP**, not HTTP or TLS—so no decryption is needed and `mitmproxy` cannot decode NetFlow UDP packets.  
*(Use `mitmproxy` only when inspecting TLS-encrypted HTTP/OTLP traffic such as `https://otel.tantrum.lab`.)*

### Method 1: Inspect Raw Wire Packets on Tantrum (`tcpdump` / `tshark` / Wireshark)

Always capture on **`-i eth0`** (not `-i any`). Using `-i any` shows every packet **3 times** as it traverses `eth0` → Docker bridge (`br-*`, DNAT to `172.18.0.x`) → container `veth`.

**Quick Syslog plain-text check (UDP/5140):**
```bash
sudo tcpdump -i eth0 -n -A udp port 5140 -c 5
```

**Capture NetFlow to `.pcap` and open in Wireshark (recommended for visual inspection):**
```bash
# 1. On Tantrum (capture 65s on eth0; if NetFlow v9/IPFIX is ever enabled, 65s catches a Template packet)
sudo tcpdump -i eth0 -n -w /tmp/netflow.pcap -G 65 -W 1 udp port 2055
sudo chmod 644 /tmp/netflow.pcap
```
```powershell
# 2. From Windows PowerShell (scp pulls remote -> local over normal SSH port 22)
scp tantrum@tantrum.lab:/tmp/netflow.pcap "$HOME\Downloads\netflow.pcap"
```
```bash
# 3. Clean up on Tantrum
rm /tmp/netflow.pcap
```
In **Wireshark**: right-click any UDP `2055` packet → **Decode As...** → set **Current** to **`CFLOW`** → **OK**.

**Decode live on Tantrum CLI with `tshark`:**
```bash
sudo tshark -i eth0 -f "udp port 2055" -d udp.port==2055,cflow -a duration:65 \
  -Y "cflow.srcaddr" \
  -T fields \
  -e cflow.srcaddr -e cflow.srcport -e cflow.dstaddr -e cflow.dstport \
  -e cflow.protocol -e cflow.octets -e cflow.packets
```

### Method 2: Inspect Internal OTel `LogRecord`s Before & After (`debug` Exporter)

To see the exact in-memory `LogRecord` structure (attribute names, types like `Str(...)` / `Int(...)`, `Body`, and `Resource attributes`), temporarily add a sampled `debug` exporter and a raw tap pipeline:

```yaml
exporters:
  debug:
    verbosity: detailed
    sampling_initial: 2        # print first 2 batches...
    sampling_thereafter: 500   # ...then 1 in 500 (protects CPU & Docker log size)

service:
  pipelines:
    # BEFORE: raw output straight from netflow/opnsense
    logs/opnsense_netflow_raw:
      receivers:
        - netflow/opnsense
      processors:
        - memory_limiter
      exporters:
        - debug

    # AFTER: existing pipeline with debug added to exporters
    logs/opnsense_netflow:
      receivers:
        - netflow/opnsense
      processors:
        - memory_limiter
        - filter/opnsense_netflow
        - transform/opnsense_enrich
        - transform/opnsense_netflow_format
      exporters:
        - signal_to_metrics/opnsense_netflow
        - otlp_http/loki_opnsense
        - debug
```

Then inspect `docker logs otel-gateway` and compare a matching `LogRecord #N` from the raw batch (`Body: Empty()`) against the processed batch (`Body: Str(...)`).

> **Resource warning:** Always use sampling and **remove the `debug` exporter and `logs/opnsense_netflow_raw` pipeline once finished**. Leaving `verbosity: detailed` enabled continuously burns CPU formatting multi-line text, grows Docker’s JSON log file, and clones NetFlow batches in memory across the two pipelines.

### Method 3: Verify Final Output in Grafana

- **Loki (Grafana Explore):** `{service_name="opnsense-netflow"}` — expand a log line to confirm the formatted `Body` and the 17 structured metadata keys.
- **Prometheus (Grafana Explore):** Query `rate(opnsense_netflow_bytes_total[5m])` or `opnsense_netflow_port_bytes_total` to verify `signal_to_metrics` counter ingestion.
