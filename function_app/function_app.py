import json
import logging
import os

import azure.functions as func
from azure.ai.projects import AIProjectClient
from azure.core.exceptions import AzureError
from azure.identity import AzureCliCredential, ManagedIdentityCredential
from openai import OpenAIError

app = func.FunctionApp(http_auth_level=func.AuthLevel.FUNCTION)

@app.route(route="agent", methods=["POST"])
def invoke_agent(req: func.HttpRequest) -> func.HttpResponse:
    try:
        body = req.get_json()
    except ValueError:
        return func.HttpResponse("Request body must be valid JSON.", status_code=400)

    if not isinstance(body, dict) or not isinstance(body.get("message"), str) or not body["message"].strip():
        return func.HttpResponse("Provide a nonempty message string.", status_code=400)

    endpoint = os.environ.get("FOUNDRY_PROJECT_ENDPOINT", "").strip()
    agent_name = os.environ.get("FOUNDRY_AGENT_NAME", "").strip()
    if not endpoint or not agent_name:
        logging.error("FOUNDRY_PROJECT_ENDPOINT and FOUNDRY_AGENT_NAME must be configured.")
        return func.HttpResponse("Foundry agent is not configured.", status_code=500)

    credential = (
        AzureCliCredential()
        if os.environ.get("AZURE_FUNCTIONS_ENVIRONMENT") == "Development"
        else ManagedIdentityCredential()
    )
    try:
        with credential, AIProjectClient(
            endpoint=endpoint, credential=credential, allow_preview=True
        ) as project:
            with project.get_openai_client(agent_name=agent_name) as client:
                response = client.responses.create(input=body["message"])
        if response.status != "completed" or not response.output_text:
            logging.error("Foundry agent returned an incomplete or empty response: %s", response.status)
            return func.HttpResponse("Foundry agent did not return a complete response.", status_code=502)
    except (AzureError, OpenAIError):
        logging.exception("Foundry agent invocation failed.")
        return func.HttpResponse("Foundry agent invocation failed.", status_code=502)

    return func.HttpResponse(
        json.dumps({"response": response.output_text}),
        status_code=200,
        mimetype="application/json",
    )