**Manually run maintenance Jobs for Fluent Bit’s saved reading positions and buffered logs.**

1. **What state they work with**

   ```text
   Container log files
       → Fluent Bit reads them
           ├─ Bookmark database: “how far have I read?”
           │    flb_kube.db
           │
           └─ Disk queue: “logs collected but waiting to be delivered”
                queue/
                    → OTel gateway → Loki
   ```

   > Both live under `/var/lib/fluent-bit/pods` on that node.

   `buffered` and `busy` profiles save both on each node:

   `survival` and `light` profiles use only memory buffering and do not maintain bookmark database. 

   > Old disk state can remain after switching profiles.

2. **What each file does**

   | File | Action | Changes saved data? |
   |---|---|---|
   | inspect-state.yam | Lists bookmark file metadata, disk queue’s file sizes, compares them with configured cap (64 MiB). | **No.** State is mounted read-only |
   | new-entries.yaml | Deletes SQLite bookmark database and its files, after checking the paths and queue size | **Yes.** Deletes bookmarks without backup; preserves the queue |

3. **Why reset bookmarks?**

   Switch a node from `buffered` to `light`, then later back to `buffered`.

   ```text
   buffered → saves reading positions on disk
       ↓
   light → collects logs without updating those saved positions
       ↓
   buffered again → finds the old saved positions
   ```

   You then have two choices:

   | Choice | Meaning |
   |---|---|
   | **Resume** | Keep the bookmarks and continue from the saved positions. This can reread logs already handled while using the memory profile. |
   | **New entries** | Abandon old bookmark or reading positions and start collect future output |

   **“New entries” can skip older lines that have not yet been collected.** It also does not mean “discard all old logs”: previously buffered queue data is preserved for delivery.

4. **How they avoid touching an active collector**

   Both jobs currently target **Whyachi**, and require lable on node:

   ```yaml
   logging.homelab/fluent-bit-paused: "true"
   ```

   Fluent Bit DaemonSet excludes running on paused nodes. The Jobs also wait for that fluent-bit pod on that node to disappear before accessing its state.

   ```text
   Pause selected node’s collector
       → wait for collector to exit
       → inspect state
       → optionally reset bookmarks
       → resume collector
   ```

   These are one-off Kubernetes **Jobs**, meaning tasks that run to completion. They have a three-minute deadline, no automatic retry, and automatic cleanup ten minutes after finishing.
