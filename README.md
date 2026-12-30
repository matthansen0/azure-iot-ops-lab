# Azure IoT Operations Lab

![Azure Arc](https://img.shields.io/badge/Azure%20Arc-Enabled-0078D4)
![Azure IoT](https://img.shields.io/badge/Azure%20IoT-Operations-0078D4?logo=microsoft-azure&logoColor=white)
![Ubuntu 24.04](https://img.shields.io/badge/Ubuntu-24.04-E95420)
![K3s](https://img.shields.io/badge/Kubernetes-K3s-326CE5)

Deploy an Ubuntu VM that runs Azure IoT Operations on an Azure Arc-enabled K3s cluster. An OPC UA simulator sends oven telemetry to Azure Event Hubs by default. An [optional Microsoft Fabric add-on](docs/fabric.md) sends the same data directly to Fabric Eventstream.

## Architecture

![An OPC UA simulator feeds Azure IoT Operations in an Azure Arc-enabled K3s cluster. Azure Event Hubs is the default destination. An optional flow sends directly to Microsoft Fabric Eventstream using system-assigned managed identity.](media/architecture.svg)

[Editable Excalidraw source](media/architecture.excalidraw)

## Quick start

Use Azure Cloud Shell in Bash mode or local Bash with the Azure CLI. Check `az account show` and run `az login` if needed. Review the [deployment requirements](docs/lab-guide.md#before-you-deploy) before starting.

Use dedicated lab resource groups. The lab creates billable Azure resources and is not hardened for production.

### Deploy

```bash
git clone https://github.com/matthansen0/azure-iot-ops-lab.git
cd azure-iot-ops-lab
chmod +x *.sh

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

### Complete setup

1. Connect to the public IP printed by `deploy.sh`, using the private key that matches the deployed public key: `ssh -i ~/.ssh/id_rsa "azureuser@<VM_PUBLIC_IP>"`.
2. On the VM, run `sudo tail -f /var/log/aio-install.log`. Open the device sign-in page shown in the log and enter the code to authenticate the VM installer separately. Allow approximately 30–45 minutes. Do not start a second installer.
3. When the log says `All done.`, [verify cluster health and fresh Event Hubs telemetry](docs/lab-guide.md#verify-the-lab).

## Clean up

This command deletes **all resources** in both resource groups. Confirm the active subscription and use only your dedicated lab groups.

```bash
./destroy.sh --compute-rg "rg-aioCompute" --ops-rg "rg-aioOps"
```

Deletion is asynchronous. Use `az group exists --name <group>` to confirm each group is gone. If you enabled Fabric, [clean it up separately](docs/fabric.md#clean-up-fabric).

## More documentation

- [Deployment, verification, and troubleshooting](docs/lab-guide.md)
- [Optional Microsoft Fabric setup and cleanup](docs/fabric.md)
- [Maintenance and contributing](docs/maintenance.md)
