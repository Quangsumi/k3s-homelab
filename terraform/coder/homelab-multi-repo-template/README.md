# Homelab multi-repo workspace

One workspace = one development pod + one persistent volume. 

All repositories share CPU, RAM, tools and Git identity. 


## Publish through the Coder UI

1. Download or create `homelab-multi-repo-template.zip`.

2. In **Templates → New template**. Upload the ZIP and name it **homelab-multi-repo**.
3. Complete the template build and create the template. Use this as a new template; it creates a new volume and does not move existing workspace files.
4. **Create workspace → homelab-multi-repo**. Name it `homelab` and choose:

   | Field | Choices | Default |
   | --- | --- | --- |
   | Git repositories | One URL per line; blank starts an empty workspace | Blank |
   | CPU limit | 0.5 / 1 / 1.5 / 2 CPUs | 1 CPU |
   | RAM limit | 1 / 1.5 / 2 GiB | 1 GiB |
   | Home disk size | 5 / 10 / 20 / 40 GiB | 5 GiB |

   Example **Git repositories**:

   ```text
   https://github.com/Quangsumi/k3s-homelab.git
   https://github.com/coder/code-server.git
   ```

5. Select **Create workspace**, then **VS Code Browser**.

```text
/home/coder/                 # Entire home lives on the same Longhorn PVC.
└── repos/                   # Browser, desktop VS Code and Zed open here.
    ├── k3s-homelab/.git/
    └── code-server/.git/
```

Optional: use **File → Add Folder to Workspace**, then **Save Workspace As**
`/home/coder/homelab.code-workspace` for a custom VS Code folder selection.

## Change Resources or add Repositories

- Open the workspace's **Settings → Parameters**: CPU/RAM and the repository list are editable; disk size is fixed at creation.

- Kubernetes memory requests scale automatically to **75% of the selected RAM limit** (`768Mi` / `1152Mi` / `1536Mi`), and CPU requests scale to `150m` (≤1 CPU) or `250m` (>1 CPU). This keeps burst overcommit low and allows PriorityClass preemption to fire before a 4.8 GiB worker runs out of physical RAM. Workspaces run in `homelab-coder` and prefer scheduling away from the `coder` server pod.

- Add another repos: Add another URL to the list and restart to clone it or clone directly inside VS Code. Removing a URL keeps its files

- Private repositories use SSH: add **Coder Git SSH key** from Account Setting to GitHub. 


## Open in Zed

Install Zed on your device; it connects over SSH to `/home/coder/repos` in the same running pod.

One-time setup on **each device**, using a Coder CLI:

```bash
coder login https://coder.lab
coder config-ssh
```

Then click **Zed** on the workspace and allow the browser to open it. 

Coder Desktop can supply the SSH integration instead. Your device must trust the lab CA and reach `coder.lab`.

## Persistence and sizing

- **Stop** removes the pod, keeps the PVC and saved work. 

- **Delete workspace** deletes its PVC. With this lab's `Retain` policy, the PV/Longhorn data remains until manually recovered or deleted.

## Local checks (no cluster access)

```bash
cd terraform/coder/homelab-multi-repo-template

# Load the modules and pinned providers.
terraform init -backend=false -lockfile=readonly 

# Check the Terraform formatting.
terraform fmt -check                            

# Verify the template configuration.
terraform validate                              

# Check the startup script syntax.
bash -n startup.sh                              
```
