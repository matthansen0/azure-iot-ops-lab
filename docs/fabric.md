# Optional Microsoft Fabric add-on

The default lab does not create Fabric resources. After [verifying Event Hubs telemetry](lab-guide.md#verify-the-lab), you can add a second flow that sends directly to a Fabric Eventstream without an Event Hubs hop. The add-on uses the [Fabric REST API](https://learn.microsoft.com/rest/api/fabric/core/workspaces/create-workspace) to create the workspace and Eventstream, and the [IoT Operations Arc extension's system-assigned managed identity](https://learn.microsoft.com/azure/iot-operations/connect-to-cloud/howto-configure-fabric-real-time-intelligence) to send events. It does not configure SAS keys.

## Prerequisites

You need Python 3, Azure CLI signed in to the same Microsoft Entra tenant as Fabric, and an active Fabric capacity that supports Eventstream. Run these commands from the deployment shell:

```bash
az extension add --name azure-iot-ops --version 2.12.0
az extension add --name k8s-extension --version 1.9.5
```

## Prepare the Eventstream

For a new workspace, use a Fabric capacity GUID (not an Azure resource ID), and a user who can create a workspace and assign it to that capacity:

```bash
python3 fabric_lab.py prepare \
  --subscription "<SUB_ID>" \
  --capacity-id "<CAPACITY_ID>" \
  --workspace-name "IoTOps Lab"
```

To create just the Eventstream in an existing workspace on an eligible capacity, replace `--capacity-id` and `--workspace-name` with `--workspace-id "<WORKSPACE_ID>"`. Use a workspace admin who can create items and grant the Arc extension identity the Contributor role. Personal **My workspace** is not supported. Prefer a dedicated workspace for the lab; Contributor is a workspace-wide grant.

Save the two IDs printed by `prepare`. If it fails after creating the workspace, check for the item before retrying; the script does not roll back the workspace.

## Connect the lab

Find the instance name with `az iot ops list --subscription "<SUB_ID>" -g rg-aioOps -o table`, then run:

```bash
python3 fabric_lab.py connect \
  --subscription "<SUB_ID>" \
  --resource-group "rg-aioOps" \
  --instance "<AIO_INSTANCE_NAME>" \
  --workspace-id "<WORKSPACE_ID>" \
  --eventstream-id "<EVENTSTREAM_ID>"
```

If the Eventstream's Custom Endpoint source is still starting, wait for it to be **Running** before retrying `connect`. This command configures `quickstart-oven-to-fabric` and `quickstart-fabric-endpoint` on the lab instance, leaving `quickstart-oven-data-flow` and its Event Hubs destination unchanged. Use one Fabric destination per lab instance; running `connect` against another Eventstream reconfigures the Fabric route.

## Verify delivery

In the Fabric portal, open the Eventstream, select the default stream, and open **Data preview**. Wait for fresh records and verify that they contain numeric `TemperatureF` and `FillWeight` values and a boolean `Spike` value. Workspace role changes can take time to propagate. A **Running** source or successful Azure CLI command alone does not verify delivery.

## Clean up Fabric

[Azure cleanup](../README.md#clean-up) does not delete anything in Fabric. Delete the dedicated lab workspace in the Fabric portal. If you used an existing workspace, delete only the lab Eventstream and remove the IoT Operations identity's workspace Contributor assignment if `connect` created it. Leave pre-existing access intact. Fabric capacity and trial lifecycle are separate from both cleanups; do not cancel a capacity shared with other workspaces.
