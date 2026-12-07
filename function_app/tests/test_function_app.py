import json
import unittest
from unittest.mock import MagicMock, patch

import azure.functions as func
from openai import OpenAIError

from function_app import app


class FunctionAppTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.functions = {function.get_function_name(): function for function in app.get_functions()}

    def test_hello_trigger_is_registered_and_returns_response(self):
        function = self.functions["hello"]
        self.assertEqual(function.get_function_name(), "hello")
        bindings = function.get_bindings()
        trigger = next(binding for binding in bindings if binding.type == "httpTrigger")
        self.assertEqual(trigger.get_dict_repr()["authLevel"], func.AuthLevel.FUNCTION)
        self.assertEqual([method.value for method in trigger.get_dict_repr()["methods"]], ["GET"])
        self.assertEqual(trigger.get_dict_repr()["route"], "hello")

        request = func.HttpRequest(method="GET", url="/api/hello", body=b"")
        response = function.get_user_function()(request)
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.get_body(), b"Hello from Azure Functions!")

    def test_agent_trigger_requires_key(self):
        function = self.functions["invoke_agent"]
        trigger = next(binding for binding in function.get_bindings() if binding.type == "httpTrigger")
        self.assertEqual(trigger.get_dict_repr()["authLevel"], func.AuthLevel.FUNCTION)
        self.assertEqual([method.value for method in trigger.get_dict_repr()["methods"]], ["POST"])

    def test_rejects_invalid_messages(self):
        for body in (b"not-json", b"[]", b'{"message": ""}', b'{"message": 42}'):
            with self.subTest(body=body):
                request = func.HttpRequest(method="POST", url="/api/agent", body=body)
                self.assertEqual(self.functions["invoke_agent"].get_user_function()(request).status_code, 400)

    @patch.dict("os.environ", {"FOUNDRY_PROJECT_ENDPOINT": "https://example.test/api/projects/test",
                              "FOUNDRY_AGENT_NAME": "test-agent",
                              "AZURE_FUNCTIONS_ENVIRONMENT": "Production"})
    @patch("function_app.AIProjectClient")
    @patch("function_app.ManagedIdentityCredential")
    def test_invokes_configured_agent_with_system_identity(self, credential_type, project_type):
        project = project_type.return_value.__enter__.return_value
        client = project.get_openai_client.return_value.__enter__.return_value
        client.responses.create.return_value = MagicMock(status="completed", output_text="Review the risk.")
        request = func.HttpRequest(method="POST", url="/api/agent", body=b'{"message":"Analyze this"}')

        response = self.functions["invoke_agent"].get_user_function()(request)

        project_type.assert_called_once_with(
            endpoint="https://example.test/api/projects/test",
            credential=credential_type.return_value,
            allow_preview=True,
        )
        credential_type.assert_called_once_with()
        project.get_openai_client.assert_called_once_with(agent_name="test-agent")
        client.responses.create.assert_called_once_with(input="Analyze this")
        self.assertEqual(response.status_code, 200)
        self.assertEqual(json.loads(response.get_body()), {"response": "Review the risk."})

    @patch.dict("os.environ", {"FOUNDRY_PROJECT_ENDPOINT": "", "FOUNDRY_AGENT_NAME": ""})
    def test_missing_configuration_fails(self):
        request = func.HttpRequest(method="POST", url="/api/agent", body=b'{"message":"hello"}')
        self.assertEqual(self.functions["invoke_agent"].get_user_function()(request).status_code, 500)

    @patch.dict("os.environ", {"FOUNDRY_PROJECT_ENDPOINT": "https://example.test/api/projects/test",
                              "FOUNDRY_AGENT_NAME": "test-agent",
                              "AZURE_FUNCTIONS_ENVIRONMENT": "Production"})
    @patch("function_app.AIProjectClient")
    @patch("function_app.ManagedIdentityCredential")
    def test_upstream_error_is_reported_without_exposing_details(self, credential_type, project_type):
        project = project_type.return_value.__enter__.return_value
        client = project.get_openai_client.return_value.__enter__.return_value
        client.responses.create.side_effect = OpenAIError("private upstream error")
        request = func.HttpRequest(method="POST", url="/api/agent", body=b'{"message":"hello"}')

        with self.assertLogs(level="ERROR"):
            response = self.functions["invoke_agent"].get_user_function()(request)

        self.assertEqual(response.status_code, 502)
        self.assertNotIn(b"private upstream error", response.get_body())


if __name__ == "__main__":
    unittest.main()
