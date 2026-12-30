# 🚀 Azure IoT Operations Lab (Ubuntu 24.04 + K3s + Device Simulation)

![Azure Arc](https://img.shields.io/badge/Azure%20Arc-Enabled-0078D4)
![Azure IoT](https://img.shields.io/badge/Azure%20IoT-Operations-0078D4?logo=microsoft-azure&logoColor=white)
![Ubuntu 24.04](https://img.shields.io/badge/Ubuntu-24.04-E95420)
![K3s](https://img.shields.io/badge/Kubernetes-K3s-326CE5)

Deploy an Ubuntu VM from **Azure Cloud Shell** or a local Bash shell. The VM sets up an end-to-end **Azure IoT Operations** (AIO) lab with K3s, Azure Arc, an OPC UA simulator, and a sample data flow to Azure Event Hubs. A separate script cleans up the lab.

## 🖼️ Architecture Diagram

![An OPC UA simulator feeds Azure IoT Operations in an Azure Arc-enabled K3s cluster. Azure Event Hubs is the default destination. An optional flow sends directly to Microsoft Fabric Eventstream using system-assigned managed identity.](media/architecture.svg)

The solid route sends transformed simulator telemetry to Azure Event Hubs. The dashed route is the optional [Fabric add-on](#optional-send-the-same-data-directly-to-microsoft-fabric): a second flow sends the same telemetry directly to Fabric Eventstream without going through the lab's Event Hubs namespace.

[Editable Excalidraw source](media/architecture.excalidraw). After editing the source, export it as a light-mode SVG with the background enabled and replace the preview above.

The diagram uses official [Azure architecture icons](https://learn.microsoft.com/azure/architecture/icons/) and [Microsoft Fabric icons](https://learn.microsoft.com/fabric/fundamentals/icons).

---

## ✨ What this automates

- **Arc-enable** a K3s cluster with cluster connect, custom locations, and workload identity.
- Deploy the **Azure IoT Operations** foundation and instance.
- Deploy the simulator and configure the sample device, asset, and data flow using the upstream quickstart template.

> [!NOTE]
> The lab adapts Microsoft's [deployment](https://learn.microsoft.com/azure/iot-operations/get-started-end-to-end-sample/quickstart-deploy) and [configuration](https://learn.microsoft.com/azure/iot-operations/get-started-end-to-end-sample/quickstart-configure) quickstarts to run on an Azure VM instead of in GitHub Codespaces.

---

## ⚠️ Prerequisite: Azure CLI Login

Use Azure Cloud Shell in Bash mode or a local Bash shell with Azure CLI, `curl`, `ssh-keygen`, and standard Unix utilities. Run `az account show` to check your Azure CLI session. If you're not signed in, run:

```bash
az login
```

This sign-in lets `deploy.sh` create the VM in the subscription passed to `--subscription`. The installer inside the VM requires a separate device-code sign-in, which must be allowed by your organization's policies.

Choose a region supported by Azure IoT Operations, such as `eastus2`, and ensure the selected VM size is available in that region and subscription.

- Use a new, dedicated pair of resource groups. Deployment creates Azure resources and incurs charges for the VM, storage, Event Hubs, public IP, and Azure IoT Operations; review [pricing](https://azure.microsoft.com/pricing/) before starting.
- You need permissions to create resources, register providers, and create role assignments. See the [deployment permissions](https://learn.microsoft.com/azure/iot-operations/deploy-iot-ops/overview-deploy#required-permissions).

---

## 🔒 Lab Security notes

- This is a test deployment, not a production-hardened environment. The VM installer signs in using your Azure user credentials.
- SSH access is restricted by an NSG rule to the public IPv4 address detected on the deployment machine. If deploying from Cloud Shell, that address may differ from your own machine's address.
- The deployment reuses the specified SSH public key if it exists. Otherwise, it generates a key pair in the environment running the script.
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

Use the public IP printed by `deploy.sh` and the private key that matches the deployed public key:

```bash
ssh -i ~/.ssh/id_rsa "azureuser@<VM_PUBLIC_IP>"
```

On the VM, follow the installer log:

```bash
sudo tail -f /var/log/aio-install.log
```

Cloud-init starts the installer automatically. Open the device sign-in page shown in the log and enter the displayed code. This signs in the VM installer, not the terminal that ran `deploy.sh`. Allow approximately 30–45 minutes for setup. Do not start a second copy of the installer while cloud-init is running.

If SSH is unavailable, read the log through the Azure VM agent instead:

```bash
az vm run-command invoke -g rg-aioCompute -n aio24 --command-id RunShellScript \
  --scripts 'tail -40 /var/log/aio-install.log' --query 'value[].message' -o tsv
```

Use the resource group and VM name from your deployment. Repeat the command to check progress. The log can contain sign-in information; don't share it publicly.

Near the end of a successful install, the log shows these stages (other output omitted):

```text
==> AIO init
==> AIO create
==> Simulator + quickstart
==> All done.
```

### Dependency versions

The install script pins the Azure CLI package, K3s installer and release, Azure CLI extensions, Helm installer and version, upstream AIO quickstart files, and simulator image. It verifies the Microsoft package-signing key and installer checksums, and APT verifies signed repository metadata. Update the pins and their checksums together, check package availability, and validate a clean deployment after changes. Pinned versions do not receive automatic security updates; maintain them for long-running labs. The existing Ubuntu utilities intentionally follow the configured package repositories so they can receive security updates; the lab-rot watcher allows those packages but flags new unpinned packages.

Run `bash tests/test-deploy.sh`, `bash tests/test-bootstrap.sh`, `bash tests/test-quickstart.sh`, and `bash tests/test-lab-rot-watch.sh` to check deployment preflight, cleanup failures, bootstrap pins, shell syntax, workload identity configuration, K3s and Arc readiness, the pinned upstream template contract, simulator failure handling, and lab-rot detection without deploying Azure resources. The tests download pinned upstream artifacts. Lab Rot Watch checks literal HTTPS links in the README and cloud-init template and reports quickstart check failures separately from its rendered simulator image check.

The VM hosts K3s and the Azure IoT Operations components; a development container would only standardize the local Bash and CLI tooling, not reproduce or validate the VM deployment. Cloud Shell or a local Bash environment is sufficient for these scripts.

### Verify the lab end to end

After the installer logs `All done.`, check the node, workloads, and IoT Operations health from the VM:

```bash
export KUBECONFIG=/etc/rancher/k3s/k3s.yaml
kubectl get nodes
kubectl get pods -n azure-iot-operations
kubectl get pods -n azure-arc
kubectl get pods -n cert-manager
sudo env KUBECONFIG="$KUBECONFIG" az iot ops check
```

If SSH is unavailable, run the health check from your deployment shell through the VM agent:

```bash
az vm run-command invoke -g rg-aioCompute -n aio24 --command-id RunShellScript \
  --scripts 'KUBECONFIG=/etc/rancher/k3s/k3s.yaml az iot ops check' --query 'value[].message' -o tsv
```

Expect the node to be `Ready`, the workloads to be healthy, and the health check summary to report no warnings or errors. Some checks can be skipped.

Confirm that the data flow delivers a fresh message, not just that Azure resources exist:

1. In the Azure portal, open the Event Hubs namespace in the operations resource group (`rg-aioOps` in the example). Open [Data Explorer](https://learn.microsoft.com/azure/event-hubs/event-hubs-data-explorer) and select `destinationeh`.
2. Choose **All partition IDs**, the `$Default` consumer group, and **Newest position**, then select **View events**. If access is denied, use an account with the **Azure Event Hubs Data Receiver** role on the lab namespace. It can take several minutes for messages to start flowing.
3. Open a new event and verify that its JSON payload contains numeric `TemperatureF` and `FillWeight` values and a boolean `Spike` value. Remove any temporary receive access after verification.

### Optional: Send the same data directly to Microsoft Fabric

The default lab does not create Fabric resources. After verifying the Event Hubs flow, you can add a second flow that sends to a Fabric Eventstream without using Event Hubs as an intermediate hop. The add-on uses the [Fabric REST API](https://learn.microsoft.com/rest/api/fabric/core/workspaces/create-workspace) to create the workspace and Eventstream, and the [IoT Operations Arc extension's system-assigned managed identity](https://learn.microsoft.com/azure/iot-operations/connect-to-cloud/howto-configure-fabric-real-time-intelligence) to send events. It does not configure SAS keys.

You need Python 3, Azure CLI signed in to the same Microsoft Entra tenant as Fabric, and an active Fabric capacity that supports Eventstream. Run these commands from the deployment shell:

```bash
az extension add --name azure-iot-ops --version 2.12.0
az extension add --name k8s-extension --version 1.9.5
```

For a new workspace, use a Fabric capacity GUID (not an Azure resource ID), and a user who can create a workspace and assign it to that capacity:

```bash
python3 fabric_lab.py prepare \
  --subscription "<SUB_ID>" \
  --capacity-id "<CAPACITY_ID>" \
  --workspace-name "IoTOps Lab"
```

To create just the Eventstream in an existing workspace on an eligible capacity, replace `--capacity-id` and `--workspace-name` with `--workspace-id "<WORKSPACE_ID>"`. Use a workspace admin who can create items and grant the Arc extension identity the Contributor role. Personal **My workspace** is not supported. Prefer a dedicated workspace for the lab; Contributor is a workspace-wide grant.

Save the two IDs printed by `prepare`. If it fails after creating the workspace, check for the item before retrying; the script does not roll back the workspace. Find the instance name with `az iot ops list --subscription "<SUB_ID>" -g rg-aioOps -o table`, then run:

```bash
python3 fabric_lab.py connect \
  --subscription "<SUB_ID>" \
  --resource-group "rg-aioOps" \
  --instance "<AIO_INSTANCE_NAME>" \
  --workspace-id "<WORKSPACE_ID>" \
  --eventstream-id "<EVENTSTREAM_ID>"
```

If the Eventstream's Custom Endpoint source is still starting, wait for it to be **Running** before retrying `connect`. This command configures `quickstart-oven-to-fabric` and `quickstart-fabric-endpoint` on the lab instance, leaving `quickstart-oven-data-flow` and its Event Hubs destination unchanged. Use one Fabric destination per lab instance; running `connect` against another Eventstream reconfigures the Fabric route.

In the Fabric portal, open the Eventstream, select the default stream, and open **Data preview**. Wait for fresh records and verify that they contain numeric `TemperatureF` and `FillWeight` values and a boolean `Spike` value. Workspace role changes can take time to propagate. A **Running** source or successful Azure CLI command alone does not verify delivery.

Run `python3 -B -m unittest discover -s tests` to test the Fabric automation without Azure or Fabric credentials.

---

## 🗑️ Clean up

These commands delete **all resources** in both resource groups. Use only dedicated lab groups and confirm the selected subscription before running them.

```bash
./destroy.sh --compute-rg "rg-aioCompute" --ops-rg "rg-aioOps"
```

The script requests both deletions and exits nonzero if either request fails. Deletion is asynchronous; use `az group exists --name <group>` to confirm each group is gone.

If you used the optional Fabric add-on, Azure cleanup does not delete anything in Fabric. Delete the dedicated lab workspace in the Fabric portal. If you used an existing workspace, delete only the lab Eventstream and remove the IoT Operations identity's workspace Contributor assignment if `connect` created it. Leave pre-existing access intact. Fabric capacity and trial lifecycle are separate from both cleanups; do not cancel a capacity shared with other workspaces.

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
