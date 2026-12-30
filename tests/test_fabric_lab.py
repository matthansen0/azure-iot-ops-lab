import base64
import io
import json
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import Mock, patch

import fabric_lab as lab


SUBSCRIPTION = "11111111-1111-1111-1111-111111111111"
CAPACITY = "22222222-2222-2222-2222-222222222222"
WORKSPACE = "33333333-3333-3333-3333-333333333333"
EVENTSTREAM = "44444444-4444-4444-4444-444444444444"
SOURCE = "55555555-5555-5555-5555-555555555555"
PRINCIPAL = "66666666-6666-6666-6666-666666666666"


class FabricLabTests(unittest.TestCase):
    def test_prepare_uses_existing_capacity_backed_workspace_without_creating_one(self):
        client = Mock()
        client.get.return_value = {"capacityId": CAPACITY}
        client.create_eventstream.return_value = {"id": EVENTSTREAM}
        args = SimpleNamespace(workspace_id=WORKSPACE, eventstream_name="lab-events")
        with redirect_stdout(io.StringIO()) as output:
            lab.prepare(client, args)
        client.get.assert_called_once_with(f"workspaces/{WORKSPACE}")
        client.request.assert_not_called()
        client.create_eventstream.assert_called_once_with(WORKSPACE, "lab-events")
        self.assertIn(EVENTSTREAM, output.getvalue())

    def test_prepare_creates_workspace_on_requested_capacity_and_reports_it_even_if_item_fails(self):
        client = Mock()
        client.request.return_value = (201, {}, {"id": WORKSPACE, "capacityId": CAPACITY})
        client.create_eventstream.side_effect = lab.LabError("Item creation failed.")
        args = SimpleNamespace(workspace_id=None, workspace_name="Lab", capacity_id=CAPACITY,
                               eventstream_name="lab-events")
        with redirect_stdout(io.StringIO()) as output:
            with self.assertRaisesRegex(lab.LabError, "Item creation failed"):
                lab.prepare(client, args)
        client.request.assert_called_once_with("POST", "workspaces",
                                               {"displayName": "Lab", "capacityId": CAPACITY}, expected=201)
        self.assertIn(WORKSPACE, output.getvalue())

    @patch.object(lab.time, "sleep")
    @patch.object(lab, "az", return_value={"accessToken": "mock"})
    def test_create_eventstream_waits_for_operation_result(self, _az, sleep):
        client = lab.Fabric(SUBSCRIPTION)
        operation = "77777777-7777-7777-7777-777777777777"
        with patch.object(client, "request", side_effect=[
            (202, {"x-ms-operation-id": operation, "Retry-After": "1"}, {}),
            (200, {"Retry-After": "2"}, {"status": "Running"}),
            (200, {}, {"status": "Succeeded"}),
            (200, {}, {"id": EVENTSTREAM}),
        ]) as request:
            self.assertEqual(client.create_eventstream(WORKSPACE, "lab-events")["id"], EVENTSTREAM)
        post, first_poll, second_poll, get_result = request.call_args_list
        self.assertEqual(post.args[:2], ("POST", f"workspaces/{WORKSPACE}/eventstreams"))
        topology = json.loads(base64.b64decode(post.args[2]["definition"]["parts"][0]["payload"]))
        source, = topology["sources"]
        stream, = topology["streams"]
        self.assertEqual(source["type"], "CustomEndpoint")
        self.assertEqual(stream["inputNodes"], [{"name": source["name"]}])
        self.assertEqual(first_poll.args, ("GET", f"operations/{operation}"))
        self.assertEqual(second_poll.args, first_poll.args)
        self.assertEqual(get_result.args, ("GET", f"operations/{operation}/result"))
        self.assertEqual([call.args[0] for call in sleep.call_args_list], [1, 2])

    def test_discovery_requires_a_running_source_and_a_fabric_service_bus_host(self):
        client = Mock()
        source = {"id": SOURCE, "type": "CustomEndpoint", "status": "Stopped"}
        client.get.return_value = {"sources": [source]}
        with self.assertRaisesRegex(lab.LabError, "running Custom Endpoint"):
            lab.kafka_destination(client, WORKSPACE, EVENTSTREAM)
        self.assertEqual(client.get.call_count, 1)

        source["status"] = "Running"
        for namespace in ("invalid.example", "namespace.servicebus.windows.net"):
            with self.subTest(namespace=namespace):
                client.get.side_effect = [{"sources": [source]}, {
                    "type": "CustomEndpoint", "fullyQualifiedNamespace": namespace,
                    "eventHubName": "es_event", "accessKeys": {"primaryKey": "not needed"},
                }]
                if namespace.startswith("invalid"):
                    with self.assertRaisesRegex(lab.LabError, "unexpected Kafka host"):
                        lab.kafka_destination(client, WORKSPACE, EVENTSTREAM)
                else:
                    self.assertEqual(lab.kafka_destination(client, WORKSPACE, EVENTSTREAM),
                                     ("namespace.servicebus.windows.net:9093", "es_event"))

    def test_existing_workspace_grant_is_reused_and_lower_role_is_not_overwritten(self):
        client = Mock()
        path = f"workspaces/{WORKSPACE}/roleAssignments"
        principal = {"id": PRINCIPAL, "type": "ServicePrincipal"}
        client.get.side_effect = [
            {"value": [], "continuationToken": "next+=/"},
            {"value": [{"principal": principal, "role": "Member"}]},
            {"value": [{"principal": principal, "role": "Viewer"}]},
        ]
        with redirect_stdout(io.StringIO()):
            lab.grant_contributor(client, WORKSPACE, PRINCIPAL)
        client.get.assert_called_with(f"{path}?continuationToken=next%2B%3D%2F")
        with self.assertRaisesRegex(lab.LabError, "lower workspace role"):
            lab.grant_contributor(client, WORKSPACE, PRINCIPAL)
        client.request.assert_not_called()

    def test_connect_applies_a_separate_route_with_the_original_source_and_transform(self):
        args = SimpleNamespace(subscription=SUBSCRIPTION, resource_group="rg-lab", instance="aio",
                               workspace_id=WORKSPACE, eventstream_id=EVENTSTREAM)
        cluster = f"/subscriptions/{SUBSCRIPTION}/resourceGroups/rg-lab/providers/Microsoft.Kubernetes/connectedClusters/lab"
        steps = [
            {"operationType": "Source", "sourceSettings": {"dataSources": ["oven-data"]}},
            {"operationType": "BuiltInTransformation", "builtInTransformationSettings": {"map": []}},
            {"operationType": "Destination", "destinationSettings": {
                "endpointRef": "eventhubs-endpoint", "dataDestination": "destinationeh",
            }},
        ]
        responses = iter([
            {"extendedLocation": {"name": "custom-location-id"}},
            {"properties": {"hostResourceId": cluster}},
            [{"extensionType": "microsoft.iotoperations", "identity": {"principalId": PRINCIPAL}}],
            {"properties": {"operations": steps}},
            None,
        ])
        client = Mock()
        client.get.return_value = {"value": []}
        client.request.return_value = (201, {}, {"id": "88888888-8888-8888-8888-888888888888"})
        applied = {}

        def az(*command):
            if command[3:5] == ("dataflow", "apply"):
                applied.update(json.loads(Path(command[-1]).read_text(encoding="utf-8")))
            else:
                return next(responses)

        with patch.object(lab, "az", side_effect=az) as cli, patch.object(
            lab, "kafka_destination", return_value=("test.servicebus.windows.net:9093", "fabric-topic"),
        ), redirect_stdout(io.StringIO()):
            lab.connect(client, args)

        client.request.assert_called_once_with("POST", f"workspaces/{WORKSPACE}/roleAssignments",
                                              {"principal": {"id": PRINCIPAL, "type": "ServicePrincipal"},
                                               "role": "Contributor"}, expected=201)
        endpoint, flow = [call.args for call in cli.call_args_list[-2:]]
        self.assertEqual(endpoint[3:7], ("dataflow", "endpoint", "create", "fabric-realtime"))
        self.assertIn("SystemAssignedManagedIdentity", endpoint)
        self.assertEqual(flow[3:5], ("dataflow", "apply"))
        self.assertNotIn("quickstart-oven-data-flow", flow)
        self.assertEqual(applied["operations"][:-1], steps[:-1])
        self.assertEqual(applied["operations"][-1]["destinationSettings"], {
            "endpointRef": endpoint[endpoint.index("--name") + 1], "dataDestination": "fabric-topic",
        })


if __name__ == "__main__":
    unittest.main()
