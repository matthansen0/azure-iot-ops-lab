# Lab guide

Start with the [README quick start](../README.md#quick-start). This guide covers prerequisites, verification, and common deployment problems.

## Before you deploy

- Use Azure Cloud Shell in Bash mode or local Bash with Azure CLI, `curl`, `ssh-keygen`, and standard Unix utilities.
- Sign in to Azure CLI to deploy into the subscription passed to `--subscription`. The VM installer requires a separate device-code sign-in that your organization's policies must allow.
- Choose an Azure IoT Operations region such as `eastus2` and check VM size availability in that region and subscription.
- Use a new, dedicated pair of resource groups. The VM, storage, Event Hubs, public IP, and Azure IoT Operations incur charges. Review [Azure pricing](https://azure.microsoft.com/pricing/) before deploying.
- Make sure you can create resources, register providers, and create role assignments. See the [required deployment permissions](https://learn.microsoft.com/azure/iot-operations/deploy-iot-ops/overview-deploy#required-permissions).

The lab adapts Microsoft's [deployment](https://learn.microsoft.com/azure/iot-operations/get-started-end-to-end-sample/quickstart-deploy) and [configuration](https://learn.microsoft.com/azure/iot-operations/get-started-end-to-end-sample/quickstart-configure) quickstarts to run on an Azure VM instead of in GitHub Codespaces. The installer Arc-enables K3s with cluster connect, custom locations, and workload identity; deploys the Azure IoT Operations foundation and instance; and configures the simulator, device, asset, and data flow from the upstream quickstart.

### Lab security

- This is not a production-hardened environment. The VM installer signs in using your Azure user credentials.
- The VM's network security group allows SSH only from the public IPv4 address detected on the deployment machine. If you deployed from Cloud Shell, that address may differ from your own machine's address.
- The deployment reuses the specified SSH public key if it exists. Otherwise, it generates a key pair in the environment running the script.
- Arc agent automatic upgrades are disabled. Maintain and upgrade the agents for a long-running lab.

## Verify the lab

After the installer logs `All done.`, run these checks from the VM:

```bash
export KUBECONFIG=/etc/rancher/k3s/k3s.yaml
kubectl get nodes
kubectl get pods -n azure-iot-operations
kubectl get pods -n azure-arc
kubectl get pods -n cert-manager
sudo env KUBECONFIG="$KUBECONFIG" az iot ops check
```

Expect the node to be `Ready`, the workloads to be healthy, and the health check summary to report no warnings or errors. Some checks can be skipped.

Confirm that the data flow delivers a fresh message, not just that Azure resources exist:

1. In the Azure portal, open the Event Hubs namespace in the operations resource group (`rg-aioOps` in the example). Open [Data Explorer](https://learn.microsoft.com/azure/event-hubs/event-hubs-data-explorer) and select `destinationeh`.
2. Choose **All partition IDs**, the `$Default` consumer group, and **Newest position**, then select **View events**. It can take several minutes for messages to start flowing. If access is denied, use an account with the **Azure Event Hubs Data Receiver** role on the lab namespace.
3. Open a new event and verify that its JSON payload contains numeric `TemperatureF` and `FillWeight` values and a boolean `Spike` value. Remove any temporary receive access after verification.

## Troubleshooting

### Check installer progress

Cloud-init starts the installer automatically. Follow `/var/log/aio-install.log` and allow approximately 30–45 minutes for setup. Do not start a second installer while cloud-init is running. Near the end of a successful install, the log shows:

```text
==> AIO init
==> AIO create
==> Simulator + quickstart
==> All done.
```

### If SSH is unavailable

Use the Azure VM agent from your deployment shell. Replace the resource group and VM name with those from your deployment.

To read the installer log, run this command. Repeat it to check progress. The log can contain sign-in information; don't share it publicly.

```bash
az vm run-command invoke -g rg-aioCompute -n aio24 --command-id RunShellScript \
  --scripts 'tail -40 /var/log/aio-install.log' --query 'value[].message' -o tsv
```

To check Azure IoT Operations health:

```bash
az vm run-command invoke -g rg-aioCompute -n aio24 --command-id RunShellScript \
  --scripts 'KUBECONFIG=/etc/rancher/k3s/k3s.yaml az iot ops check' --query 'value[].message' -o tsv
```

### If cleanup reports an error

The [cleanup script](../README.md#clean-up) requests both resource group deletions and exits nonzero if either request fails. Check the reported error and confirm each group's status separately with `az group exists --name <group>`. Azure cleanup does not remove [Fabric resources](fabric.md#clean-up-fabric).
