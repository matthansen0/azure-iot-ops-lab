# Maintenance and contributing

Open an issue for a bug, suggestion, or major change. Pull requests should follow the existing style and update any affected documentation.

## Dependency versions

The install script pins the Azure CLI package, K3s installer and release, Azure CLI extensions, Helm installer and version, upstream Azure IoT Operations quickstart files, and simulator image. It verifies the Microsoft package-signing key and installer checksums, and APT verifies signed repository metadata.

Update pins and checksums together, check package availability, and validate a clean deployment after changes. Pinned versions do not receive automatic security updates; maintain them for long-running labs. The existing Ubuntu utilities intentionally follow the configured package repositories so they can receive security updates. Lab Rot Watch allows those utilities but flags new unpinned packages.

The VM hosts K3s and Azure IoT Operations. A dev container could standardize local Bash and CLI tooling, but it would not reproduce or validate the VM deployment. Use Azure Cloud Shell or local Bash for these scripts.

## Run the checks

Run these commands from the repository root without deploying Azure resources or signing in to Azure or Fabric:

```bash
bash tests/test-deploy.sh
bash tests/test-bootstrap.sh
bash tests/test-quickstart.sh
bash tests/test-lab-rot-watch.sh
python3 -B -m unittest discover -s tests
```

The shell tests cover deployment preflight, cleanup failures, bootstrap pins, shell syntax, workload identity configuration, K3s and Arc readiness, the pinned upstream template contract, simulator failure handling, and lab-rot detection. They download pinned upstream artifacts. The Python tests cover the optional Fabric automation.

Lab Rot Watch checks literal HTTPS links in the [README](../README.md), the Markdown guides in `docs/`, and the cloud-init template. It reports quickstart check failures separately from its rendered simulator image check.

## Update the diagram

Edit the [Excalidraw source](../media/architecture.excalidraw), then export a light-mode SVG with the background enabled to replace the [README preview](../media/architecture.svg). The diagram uses official [Azure architecture icons](https://learn.microsoft.com/azure/architecture/icons/) and [Microsoft Fabric icons](https://learn.microsoft.com/fabric/fundamentals/icons).

## Future enhancements

- Automate next steps for data ingestion and visualization.
- Support Azure-managed SSH key resources for VM login.
- Add cost estimation or a resource summary.
