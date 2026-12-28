# 🚀 Azure IoT Operations Lab (Ubuntu 24.04 + K3s + Device Simulation)

![Azure Arc](https://img.shields.io/badge/Azure%20Arc-Enabled-0078D4)
![Azure IoT](https://img.shields.io/badge/Azure%20IoT-Operations-0078D4?logo=microsoft-azure&logoColor=white)
![Ubuntu 24.04](https://img.shields.io/badge/Ubuntu-24.04-E95420)
![K3s](https://img.shields.io/badge/Kubernetes-K3s-326CE5)

Spin up an Ubuntu VM and let it **self‑provision** an end‑to‑end **Azure IoT Operations** (AIO) lab: K3s, Arc connect, AIO foundation, the **embedded quickstarts** (devices, assets, data flow), and a simulator — all from **Azure Cloud Shell** with two scripts. Tear it down with one more.

## 🖼️ Architecture Diagram

![Diagram](media/diagram.png)

---

## ✨ What this automates

- **Arc‑enable** a K3s cluster and turn on **cluster‑connect** + **custom locations** features.  
- Deploy **Azure IoT Operations** (foundation + instance).  
- Run the two **official AIO quickstarts** end‑to‑end (this repo embeds their steps):
  - **[Deploy AIO (quickstart)](https://learn.microsoft.com/azure/iot-operations/)** 
  - **[Configure your cluster (quickstart)](https://learn.microsoft.com/azure/iot-operations/get-started-end-to-end-sample/quickstart-configure)**

> [!NOTE]
> *There is existing automated builds in the above documentation to run this in Codespaces, but the purpose of this repo is to build it out in a VM for a longer-term lab.*

---

## ⚠️ Prerequisite: Azure CLI Login

The assumption is that this deployment will be done from bash in Azure Cloud Shell. Even if you are in Cloud Shell already, it's a good idea before running the deployment script to make sure that you've logged in to Azure CLI, to set the subscription and get a refreshed token:

```bash
az login
```

Choose a region supported by Azure IoT Operations, such as `eastus2`, and ensure the selected VM size is available in that region and subscription.

- Use a new, dedicated pair of resource groups. Deployment creates Azure resources and incurs charges for the VM, storage, Event Hubs, public IP, and Azure IoT Operations; review [pricing](https://azure.microsoft.com/pricing/) before starting.
- You need permissions to create resources, register providers, and create role assignments. See the [deployment permissions](https://learn.microsoft.com/azure/iot-operations/deploy-iot-ops/overview-deploy#required-permissions).
- Run from a Bash environment with Azure CLI, `curl`, `ssh-keygen`, and standard Unix utilities. The deployment machine and the VM each require an Azure sign-in. Device-code sign-in must be allowed by your organization's policies.

---

## 🔒 Lab Security notes

- This is a test deployment, not a production-hardened environment. The VM installer signs in using your Azure user credentials.
- SSH access is restricted by an NSG rule to the public IPv4 address detected on the deployment machine. If deploying from Cloud Shell, that address may differ from your own machine's address.
- A local SSH key pair is generated on your local machine for authentication.
- Arc agent automatic upgrades are disabled; maintain and upgrade the agents for a long-running lab.

## 🧪 Quick start

```bash
git clone https://github.com/matthansen0/azure-iot-ops-lab.git
cd azure-iot-ops-lab
chmod +x *.sh
```

*Deploy the VM and start the installer*

```bash
./deploy.sh \
  --subscription "<SUB_ID>" \
  --location "eastus2" \
  --compute-rg "rg-aioCompute" \
  --ops-rg "rg-aioOps" \
  --vm-name "aio24" \
  --ssh-public-key "$HOME/.ssh/id_rsa.pub" \
  --storage-account "aio$(date +%s)" \
  --schema-registry "aioqs-sr" \
  --schema-namespace "aioqs-ns"
```

### Complete the installer sign-in

```bash
ssh -i ~/.ssh/id_rsa azureuser@<VM_PUBLIC_IP>
```

```bash
sudo tail -f /var/log/aio-install.log
```

Cloud-init starts the installer automatically. Follow the log and complete the Azure device-code sign-in when prompted; the installer takes approximately 30–45 minutes. Do not start a second copy of the installer while cloud-init is running.

If SSH is unavailable, read the log through the Azure VM agent instead:

```bash
az vm run-command invoke -g rg-aioCompute -n aio24 --command-id RunShellScript \
  --scripts 'tail -40 /var/log/aio-install.log' --query 'value[].message' -o tsv
```

Use the resource group and VM name from your deployment. The log can contain sign-in information; don't share it publicly.

![Install Script](media/install-script.png)

### Dependency versions

The install script pins the Azure CLI package, K3s installer and release, Azure CLI extensions, Helm installer and version, upstream AIO quickstart files, and simulator image. It verifies the Microsoft package-signing key and installer checksums, and APT verifies signed repository metadata. Update the pins and their checksums together, check package availability, and validate a clean deployment after changes. Pinned versions do not receive automatic security updates; maintain them for long-running labs. The existing Ubuntu utilities intentionally follow the configured package repositories so they can receive security updates; the lab-rot watcher allows those packages but flags new unpinned packages.

Run `bash tests/test-deploy.sh`, `bash tests/test-bootstrap.sh`, `bash tests/test-quickstart.sh`, and `bash tests/test-lab-rot-watch.sh` to check deployment preflight, cleanup failures, bootstrap pins, shell syntax, workload identity configuration, K3s and Arc readiness, the pinned upstream template contract, simulator failure handling, and lab-rot detection without deploying Azure resources. The tests download pinned upstream artifacts. Lab Rot Watch checks literal HTTPS links in the README and cloud-init template and reports quickstart check failures separately from its rendered simulator image check.

The VM hosts K3s and the Azure IoT Operations components; a development container would only standardize the local Bash and CLI tooling, not reproduce or validate the VM deployment. Cloud Shell or a local Bash environment is sufficient for these scripts.

### Verify (optional)

```bash
# On the VM (or via Arc)
kubectl get nodes
kubectl get pods -n azure-iot-operations
kubectl get pods -n azure-arc
kubectl get pods -n cert-manager

# In Azure
az iot ops list -g rg-aioOps -o table
```

> View install logs on the VM:
>
> ```bash
> tail -40 /var/log/aio-install.log
> ```

> [!TIP]
> The quickstart's data flow sends simulator messages to an Event Hubs destination.

---

## 🗑️ Clean up

These commands delete **all resources** in both resource groups. Use only dedicated lab groups and confirm the selected subscription before running them.

```bash
./destroy.sh --compute-rg "rg-aioCompute" --ops-rg "rg-aioOps"
```

The script requests both deletions and exits nonzero if either request fails. Deletion is asynchronous; use `az group exists --name <group>` to confirm each group is gone.

---

## 🤝 Contributing

Contributions are welcome! If you have suggestions, bug reports, or improvements, please open an issue or submit a pull request. For major changes, please open an issue first to discuss what you would like to change.

Please ensure your pull request adheres to the existing style and includes relevant documentation or examples where appropriate.

---

## 📝 To-Do

- [ ] Add "next steps" automation for data ingestion and visualization
- [ ] Add support for password Azure-managed SSH key resources for VM login
- [ ] Add cost estimation or resource summary
- [x] Create architecture diagram
