#!/usr/bin/env python3
"""Optional direct-to-Fabric destination for the Azure IoT Operations lab."""

import argparse
import base64
import json
import re
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path
from urllib.error import HTTPError, URLError
from urllib.parse import urlencode
from urllib.request import HTTPRedirectHandler, Request, build_opener
from uuid import UUID


FABRIC = "https://api.fabric.microsoft.com"
SOURCE = "IoTOperations"
QUICKSTART_FLOW = "quickstart-oven-data-flow"
FABRIC_FLOW = "quickstart-oven-to-fabric"
FABRIC_ENDPOINT = "quickstart-fabric-endpoint"
PROFILE = "default"


class LabError(Exception):
    pass


class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


def guid(value):
    try:
        return str(UUID(value))
    except (AttributeError, TypeError, ValueError):
        raise ValueError("Expected a GUID.") from None


def resource_guid(value, label):
    try:
        return guid(value)
    except ValueError:
        raise LabError(f"Missing or invalid {label} in the service response.") from None


def az(subscription, *args):
    executable = shutil.which("az.cmd" if sys.platform == "win32" else "az")
    if not executable:
        raise LabError("Azure CLI is required. Install it and sign in with az login.")
    command = [executable]
    if sys.platform == "win32":
        # Use the MSI launcher directly so cmd.exe doesn't reinterpret arguments.
        python = Path(executable).parent.parent / "python.exe"
        if not python.is_file():
            raise LabError("Use the Azure CLI Windows MSI installation or run the add-on in a Linux shell.")
        command = [str(python), "-IBm", "azure.cli"]
    result = subprocess.run(
        [*command, *args, "--subscription", subscription, "--only-show-errors", "-o", "json"],
        stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, text=True, encoding="utf-8", timeout=300, check=True,
    )
    return json.loads(result.stdout) if result.stdout.strip() else None


class Fabric:
    def __init__(self, subscription):
        self.opener = build_opener(NoRedirect())
        self.token = az(subscription, "account", "get-access-token", "--resource", FABRIC)["accessToken"]

    def request(self, method, path, payload=None, expected=200):
        request = Request(
            f"{FABRIC}/v1/{path}",
            data=None if payload is None else json.dumps(payload).encode(),
            headers={"Authorization": f"Bearer {self.token}", "Content-Type": "application/json"},
            method=method,
        )
        try:
            with self.opener.open(request, timeout=25) as response:
                body = response.read()
                if response.status not in ((expected,) if isinstance(expected, int) else expected):
                    raise LabError(f"Unexpected HTTP {response.status} from Fabric {method} {path}.")
                return response.status, response.headers, json.loads(body) if body else {}
        except HTTPError as error:
            try:
                code = json.load(error).get("errorCode", "")
            except (json.JSONDecodeError, AttributeError):
                code = ""
            detail = f" ({code})" if isinstance(code, str) and re.fullmatch(r"[A-Za-z0-9_]+", code) else ""
            raise LabError(f"Fabric {method} {path} failed: HTTP {error.code}{detail}.") from None
        except URLError as error:
            raise LabError(f"Fabric {method} {path} could not be reached: {error.reason}.") from None

    def get(self, path):
        return self.request("GET", path)[2]

    def create_eventstream(self, workspace, name):
        topology = {
            "sources": [{"name": SOURCE, "type": "CustomEndpoint", "properties": {}}],
            "streams": [{
                "name": f"{name}-stream",
                "type": "DefaultStream",
                "properties": {},
                "inputNodes": [{"name": SOURCE}],
            }],
            "destinations": [],
            "operators": [],
            "compatibilityLevel": "1.1",
        }
        status, headers, item = self.request("POST", f"workspaces/{workspace}/eventstreams", {
            "displayName": name,
            "definition": {"parts": [{
                "path": "eventstream.json",
                "payloadType": "InlineBase64",
                "payload": base64.b64encode(json.dumps(topology).encode()).decode("ascii"),
            }]},
        }, expected=(201, 202))
        if status == 201:
            return item

        operation = resource_guid(headers.get("x-ms-operation-id"), "Eventstream operation ID")
        deadline = time.monotonic() + 300
        while True:
            retry = headers.get("Retry-After", "5")
            delay = max(1, int(retry)) if retry.isascii() and retry.isdecimal() else 5
            if time.monotonic() + delay >= deadline:
                raise LabError(f"Eventstream operation {operation} did not finish within five minutes. "
                               "Check the workspace before retrying.")
            time.sleep(delay)
            _, headers, state = self.request("GET", f"operations/{operation}")
            if state.get("status") == "Succeeded":
                return self.get(f"operations/{operation}/result")
            if state.get("status") not in ("NotStarted", "Running", "Undefined"):
                status = state.get("status")
                if status not in ("Failed", "Canceled", "Cancelled"):
                    status = "unknown"
                raise LabError(f"Eventstream operation {operation} ended with status {status}.")


def prepare(client, args):
    if args.workspace_id:
        workspace = client.get(f"workspaces/{args.workspace_id}")
        workspace_id = args.workspace_id
        resource_guid(workspace.get("capacityId"), "capacity ID for the existing workspace")
    else:
        _, _, workspace = client.request("POST", "workspaces", {
            "displayName": args.workspace_name,
            "capacityId": args.capacity_id,
        }, expected=201)
        workspace_id = resource_guid(workspace.get("id"), "new workspace ID")
        print(f"Created workspace {workspace_id}. Delete it separately from the Azure resource groups.", flush=True)
        if resource_guid(workspace.get("capacityId"), "new workspace capacity ID") != args.capacity_id:
            raise LabError("The new workspace is not on the requested Fabric capacity.")

    stream = client.create_eventstream(workspace_id, args.eventstream_name)
    stream_id = resource_guid(stream.get("id"), "Eventstream ID")
    print(f"Workspace ID:   {workspace_id}\nEventstream ID: {stream_id}")


def kafka_destination(client, workspace, eventstream):
    path = f"workspaces/{workspace}/eventstreams/{eventstream}"
    topology = client.get(f"{path}/topology")
    sources = [source for source in topology["sources"] if source["type"] == "CustomEndpoint"]
    if len(sources) != 1 or sources[0].get("status") != "Running":
        raise LabError("The Eventstream must have exactly one running Custom Endpoint source.")
    source_id = resource_guid(sources[0].get("id"), "Custom Endpoint source ID")
    connection = client.get(f"{path}/sources/{source_id}/connection")
    if connection.get("type") == "CustomEndpoint":
        host = connection.get("fullyQualifiedNamespace", "") + ":9093"
        topic = connection.get("eventHubName", "")
    elif connection.get("type") == "KafkaEndpoint":
        if connection.get("securityProtocol") != "SASL_SSL" or not any(
            auth.get("saslMechanism") == "OAuthBearer" for auth in connection.get("authentications", [])
        ):
            raise LabError("The Kafka connection must support TLS and OAuth.")
        host = connection.get("bootstrapServer", "")
        topic = connection.get("topicName", "")
    else:
        raise LabError("Fabric did not return a supported Eventstream connection.")
    if not re.fullmatch(r"[a-zA-Z0-9-]+\.servicebus\.windows\.net:9093", host) or not re.fullmatch(
        r"[a-zA-Z0-9_-]+", topic
    ):
        raise LabError("Fabric returned an unexpected Kafka host or topic; no destination was configured.")
    return host, topic


def grant_contributor(client, workspace, principal):
    path = f"workspaces/{workspace}/roleAssignments"
    continuation = ""
    seen = set()
    while True:
        page = client.get(path + continuation)
        for assignment in page["value"]:
            identity = assignment["principal"]
            if identity.get("type") == "ServicePrincipal" and identity.get("id", "").lower() == principal:
                if assignment["role"] not in ("Contributor", "Member", "Admin"):
                    raise LabError("The IoT Operations identity already has a lower workspace role. "
                                   "Review it in Fabric before retrying.")
                print("The IoT Operations identity already has workspace access.")
                return
        token = page.get("continuationToken")
        if not token:
            break
        if token in seen:
            raise LabError("Fabric returned a repeated workspace role continuation token.")
        seen.add(token)
        continuation = "?" + urlencode({"continuationToken": token})

    _, _, assignment = client.request("POST", path, {
        "principal": {"id": principal, "type": "ServicePrincipal"},
        "role": "Contributor",
    }, expected=201)
    assignment_id = resource_guid(assignment.get("id"), "new workspace role assignment ID")
    print(f"Created Fabric workspace Contributor assignment {assignment_id}.", flush=True)


def connect(client, args):
    cli = (args.subscription, "iot", "ops")
    scope = ("--resource-group", args.resource_group, "--instance", args.instance)
    instance = az(*cli, "show", "--resource-group", args.resource_group, "--name", args.instance)
    custom_location = instance["extendedLocation"]["name"]
    cluster_id = az(args.subscription, "resource", "show", "--ids", custom_location,
                    "--api-version", "2021-08-31-preview")["properties"]["hostResourceId"]
    cluster_prefix = (f"/subscriptions/{args.subscription}/resourceGroups/{args.resource_group}"
                      "/providers/Microsoft.Kubernetes/connectedClusters/")
    cluster_name = cluster_id[len(cluster_prefix):]
    if not cluster_id.lower().startswith(cluster_prefix.lower()) or not re.fullmatch(r"[\w.-]+", cluster_name):
        raise LabError("The IoT Operations instance does not point to an Arc cluster in the requested group.")
    extensions = az(args.subscription, "k8s-extension", "list", "--cluster-type", "connectedClusters",
                    "--cluster-name", cluster_name, "--resource-group", args.resource_group)
    iot_extensions = [extension for extension in extensions
                      if extension["extensionType"].lower() == "microsoft.iotoperations"]
    if len(iot_extensions) != 1:
        raise LabError("Expected one IoT Operations extension on the instance's Arc cluster.")
    principal = resource_guid((iot_extensions[0].get("identity") or {}).get("principalId"),
                              "IoT Operations Arc extension principal ID")

    quickstart = az(*cli, "dataflow", "show", *scope, "--profile", PROFILE, "--name", QUICKSTART_FLOW)
    operations = quickstart["properties"]["operations"]
    destinations = [step for step in operations if step["operationType"] == "Destination"]
    if len(destinations) != 1 or destinations[0]["destinationSettings"]["dataDestination"] != "destinationeh":
        raise LabError("The original Event Hubs quickstart flow is not configured as expected.")

    host, topic = kafka_destination(client, args.workspace_id, args.eventstream_id)
    destinations[0]["destinationSettings"] = {"endpointRef": FABRIC_ENDPOINT, "dataDestination": topic}
    grant_contributor(client, args.workspace_id, principal)
    az(*cli, "dataflow", "endpoint", "create", "fabric-realtime", *scope, "--name", FABRIC_ENDPOINT,
       "--host", host, "--auth-type", "SystemAssignedManagedIdentity")
    with tempfile.TemporaryDirectory() as directory:
        config = Path(directory) / "dataflow.json"
        config.write_text(json.dumps({"mode": "Enabled", "operations": operations}), encoding="utf-8")
        az(*cli, "dataflow", "apply", *scope, "--profile", PROFILE, "--name", FABRIC_FLOW,
           "--config-file", str(config))
    print("Fabric flow configured. Verify fresh simulator events in the Fabric Eventstream before declaring success.")


def parse_args(argv):
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    prep = commands.add_parser("prepare", help="Create an Eventstream in an existing or new workspace")
    conn = commands.add_parser("connect", help="Grant workspace access and configure a separate IoT data flow")
    for command in (prep, conn):
        command.add_argument("--subscription", required=True, type=guid)
    workspace = prep.add_mutually_exclusive_group(required=True)
    workspace.add_argument("--workspace-id", type=guid)
    workspace.add_argument("--capacity-id", type=guid)
    prep.add_argument("--workspace-name")
    prep.add_argument("--eventstream-name", default="iot-operations-lab")
    conn.add_argument("--workspace-id", required=True, type=guid)
    conn.add_argument("--eventstream-id", required=True, type=guid)
    conn.add_argument("--resource-group", required=True)
    conn.add_argument("--instance", required=True)
    args = parser.parse_args(argv)
    if args.command == "prepare" and bool(args.capacity_id) != bool(args.workspace_name):
        prep.error("--workspace-name must be used with --capacity-id, not --workspace-id.")
    return args


def main():
    args = parse_args(sys.argv[1:])
    try:
        client = Fabric(args.subscription)
        (prepare if args.command == "prepare" else connect)(client, args)
    except (LabError, OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError) as error:
        print(f"ERROR: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
