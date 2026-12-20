# Elastic Air-Gap Kit | Phase 1 Rebuild Guide

**Status:** Development baseline captured; portable rebuild **not yet tested**. Production configuration and fully offline media are pending.

## Purpose

Reproduce the working Rocky Linux/RKE2 development installation of ECK-managed Elasticsearch and Kibana on another computer, using Bash and Helm rather than Ansible. Keep development and production configurations separate. Do not apply production manifests to the one-node development cluster.

## Tested development versions

| Component | Version / configuration |
|---|---|
| Rocky Linux | 10.x under WSL2 (development host) |
| RKE2 | v1.37.4+rke2r1, single node |
| Helm | v3.22.2 |
| Longhorn | v1.13.0, **one replica for development only** |
| ECK operator | 3.6.0 |
| Elasticsearch | 9.5.6, one node, 10Gi Longhorn PVC |
| Kibana | 9.5.6, one instance |

Validated on the original machine: RKE2 node Ready; Longhorn Helm release deployed; PVC provisioned, mounted, written and read; ECK Helm release deployed; Elasticsearch green/Ready with HTTPS API reporting 9.5.6; Kibana green and reachable by HTTPS port-forward.

## Repository layout

```text
elastic-airgap-kit/
  charts/
    eck-operator-3.6.0.tgz
    longhorn-1.13.0.tgz
  config/
    eck-values.yaml
    longhorn-values.yaml
    rke2-config.yaml
    rke2-canal.conf
    longhorn.conf
    longhorn-mount.service
    rke2-longhorn.conf
  manifests/
    dev/elasticsearch-dev.yaml
    dev/kibana-dev.yaml
    prod/                 # pending, collect on production machine
  scripts/
    01-prepare-host.sh
    02-install-rke2.sh
    03-install-longhorn.sh
    04-install-eck.sh
    05-deploy-elasticsearch.sh
    06-deploy-kibana.sh
  images/                 # pending air-gap image archives
  docs/
```

## Safety and prerequisites

1. These scripts are **not yet end-to-end tested** on a fresh machine. Review them before execution and use a disposable test host first.
2. `01-prepare-host.sh` installs packages using `dnf` and needs reachable repositories. `02-install-rke2.sh` downloads the installer and RKE2 artifacts. The kit is **not fully offline**.
3. `03-install-longhorn.sh` and `04-install-eck.sh` use local chart archives, but container images must still be present in the cluster runtime or reachable through a configured registry.
4. Helm and kubectl must be available on the target host; the scripts do not install Helm. Check `helm version --short` and `kubectl version --client`.
5. `config/rke2-config.yaml` uses `write-kubeconfig-mode: "0600"`. This is intentional. Run kubectl/Helm with an account authorized to read `/etc/rancher/rke2/rke2.yaml`; do not loosen the file's permissions for convenience.
6. Do **not** copy the original host's `/etc/rancher/rke2/rke2.yaml`, cluster tokens, TLS private keys, Kubernetes Secrets, or passwords into Git.
7. Check SELinux status and RKE2's SELinux policy requirements before using the tar-based RKE2 installer on an enforcing host.
8. `config/longhorn-values.yaml` configures a single storage replica, unsuitable for production redundancy. Confirm target disk capacity and storage performance before deploying Elasticsearch.
9. The root mount propagation adjustment is WSL2 development-specific. Review host mount requirements on other Linux environments before enabling it. Do not blindly change production root mount propagation.

## Rebuild order (fresh development host)

From the kit root, review each script and configuration. **Do not run these scripts on the existing working host.**

### 1. Prepare Rocky Linux

```bash
bash -n scripts/01-prepare-host.sh
sudo bash scripts/01-prepare-host.sh
```

This installs iSCSI, NFS, cryptsetup, device-mapper and networking utilities, installs the Canal NetworkManager exclusion and module configuration, enables `iscsid`, and installs the Longhorn mount service. On the original WSL2 host, NetworkManager was incorrectly managing `cali*` interfaces; excluding them and restarting the distribution restored networking.

**Reboot the target host/distribution** after preparation. Verify:

```bash
systemctl is-active iscsid
systemctl is-active longhorn-mount.service
findmnt -o TARGET,PROPAGATION /
findmnt -o TARGET,PROPAGATION -T /var/lib/longhorn
nmcli device status
```

On the WSL2 test machine, `/` and `/var/lib/longhorn` needed `shared` propagation. The root mount adjustment was necessary because the Longhorn instance manager mounted `/` at `/host`. The dedicated systemd service and RKE2 drop-in preserve startup order.

### 2. Install RKE2

```bash
bash -n scripts/02-install-rke2.sh
sudo bash scripts/02-install-rke2.sh
sudo systemctl status rke2-server --no-pager
sudo /var/lib/rancher/rke2/bin/kubectl --kubeconfig /etc/rancher/rke2/rke2.yaml get nodes
```

The installer pins RKE2 `v1.37.4+rke2r1` and uses the **online tarball** method. Wait for the node to report `Ready`; first startup can take time. Do not copy the development cluster's kubeconfig or token to another machine.

For subsequent commands, use an authorized shell with `KUBECONFIG=/etc/rancher/rke2/rke2.yaml` and RKE2's kubectl in PATH. `sudo` may be required due to `0600` kubeconfig permissions.

### 3. Install Longhorn

```bash
bash -n scripts/03-install-longhorn.sh
sudo -E bash scripts/03-install-longhorn.sh
sudo kubectl --kubeconfig /etc/rancher/rke2/rke2.yaml get pods -n longhorn-system
sudo kubectl --kubeconfig /etc/rancher/rke2/rke2.yaml get storageclass
```

The chart is local but the images are not bundled. Before installation, consider running `longhornctl check preflight` if longhornctl is installed. Verify all pods become Ready and the `longhorn` StorageClass exists. Test a disposable PVC and a pod write/read operation before using the storage for Elasticsearch.

### 4. Install ECK

```bash
bash -n scripts/04-install-eck.sh
sudo -E bash scripts/04-install-eck.sh
sudo kubectl --kubeconfig /etc/rancher/rke2/rke2.yaml get crds | grep elastic.co
```

Wait for the operator pod and CRDs to become ready before applying Elasticsearch.

### 5. Deploy Elasticsearch development manifest

```bash
bash -n scripts/05-deploy-elasticsearch.sh
sudo -E bash scripts/05-deploy-elasticsearch.sh
sudo kubectl --kubeconfig /etc/rancher/rke2/rke2.yaml get elasticsearch,pvc -n elastic-system
```

Expected: Elasticsearch version 9.5.6, one node, green/Ready; a 10Gi PVC Bound using Longhorn. The manifest disables mmap for development; production should instead configure the host's `vm.max_map_count` appropriately.

### 6. Deploy Kibana development manifest

```bash
bash -n scripts/06-deploy-kibana.sh
sudo -E bash scripts/06-deploy-kibana.sh
sudo kubectl --kubeconfig /etc/rancher/rke2/rke2.yaml get kibana -n elastic-system
```

Expected: Kibana version 9.5.6, green. ECK configures the Elasticsearch reference and HTTPS.

**Script caveat:** All six scripts were syntax checked, not integration tested. Inspect `kubectl wait` behavior and actual readiness on a fresh target; scripts may need adjustment to handle slow image pulls and transient reconciliation.

## Access and verification

From an authorized Rocky Linux shell:

```bash
kubectl port-forward -n elastic-system svc/elasticsearch-es-http 9200:9200
```

In another shell, retrieve the `elastic` password securely from the `elasticsearch-es-elastic-user` Secret and query `https://127.0.0.1:9200/` using TLS. Do not print or commit the password.

For Kibana:

```bash
kubectl port-forward -n elastic-system svc/kibana-kb-http 5601:5601
```

In a Windows browser on the same WSL2 machine, use **https://127.0.0.1:5601/login** (HTTPS, not HTTP). Development certificates may produce a browser trust warning. Do not disable certificate validation in production.

## Known issues encountered and fixes

- Longhorn manager `CreateContainerError`: `/var/lib/longhorn` mounted on private `/`; fixed with dedicated shared bind mount.
- Longhorn instance manager `CreateContainerError`: root `/` private; temporary nonrecursive `mount --make-shared /` fixed it on WSL2; persisted through the host mount service.
- Driver deployer waited for backend; DNS and pod networking failed. NetworkManager had been managing `cali*` interfaces. `rke2-canal.conf` excludes Canal interfaces; restart required.
- RKE2 API refused connections immediately after WSL2 restart while RKE2 was still activating. Waited for node Ready rather than deleting old sandboxes.
- Kibana Windows browser initially failed when using HTTP. HTTPS port-forward worked and returned a redirect to `/login`.

## Production phase: deferred until access to existing environment

Collect actual production node labels, placement/failure domains, existing Elasticsearch and Kibana specs, storage classes/Longhorn replica policy, disk capacity, TLS/ingress/identity, snapshot policies, image registry, and resource limits **on the other machine**. Do not infer these from WSL2. Production manifests are intentionally not included in this copy yet.

Original requested Elasticsearch shape: hot x2 (50Gi each), warm x1 (250Gi), cold x1 (500Gi), ML x1 (20Gi). Production master quorum and dedicated-master strategy must be reviewed before applying any manifests. Kibana replica count and resource sizing also require production validation.

## Air-gap work remaining

- Acquire and verify RKE2 binary/tarball, installer and RKE2 system image archives for the pinned version.
- Bundle/mirror all Longhorn, CSI, ECK, Elasticsearch and Kibana container images with checksums; include registry configuration and image import procedure.
- Supply Helm binary/package, OS RPM dependency mirror or local packages, and any SELinux policy packages needed on the target.
- Create a separate **offline** RKE2 installation path. Do not use `02-install-rke2.sh` on a disconnected machine as written.
- Test the complete rebuild on a clean target, including a reboot, pod-to-pod DNS, Longhorn PVC attach/write/read, Elasticsearch API and Kibana login.
- Capture and review production manifests from the existing environment before adding them under `manifests/prod/`.

## Source references

- [RKE2 installation methods](https://docs.rke2.io/install/methods)
- [RKE2 air-gap installation](https://docs.rke2.io/install/airgap)
- [RKE2 networking known issues](https://docs.rke2.io/known_issues)
- [Longhorn 1.13 installation requirements](https://longhorn.io/docs/1.13.0/deploy/install/)
- [Longhorn 1.13 air-gap installation](https://longhorn.io/docs/1.13.0/deploy/install/airgap/)
- [Elastic ECK documentation](https://www.elastic.co/docs/deploy-manage/deploy/cloud-on-k8s)
