import base64
import hashlib
import json
import os
import re

import boto3
from botocore.exceptions import ClientError

region = os.environ["AWS_REGION"]
table = boto3.client("dynamodb", region_name=region)
table_name = os.environ["TABLE_NAME"]

def response(http_code, **data):
    return {"statusCode": http_code, "headers": {"content-type": "application/json",
            "cache-control": "no-store"}, "body": json.dumps({"region": region, "version": "1", **data})}

def read(order_id):
    return table.get_item(TableName=table_name, Key={"order_id": {"S": order_id}},
                          ConsistentRead=True).get("Item")

def handler(event, context):
    route = event["routeKey"]
    if os.environ["WITHDRAWN"] == "true":
        return response(503, status="unavailable")
    if route == "GET /health":
        return response(200, status="ready") if read("seed-101") else response(503, status="initializing")
    order_id = event.get("pathParameters", {}).get("id", "")
    if not re.fullmatch(r"[a-zA-Z0-9-]{1,64}", order_id):
        return response(400, error="invalid order ID")
    if route == "GET /orders/{id}":
        item = read(order_id)
        if not item:
            return response(404)
        return response(200, order_id=order_id, order=json.loads(item["payload"]["S"]),
                        fingerprint=item["fingerprint"]["S"])
    if route != "PUT /orders/{id}" or order_id.startswith("seed-"):
        return response(403)
    try:
        body = event.get("body", "")
        if event.get("isBase64Encoded"):
            body = base64.b64decode(body, validate=True)
        data = json.loads(body)
        if not isinstance(data, dict) or set(data) != {"sku", "quantity"}:
            raise ValueError()
        if not isinstance(data["sku"], str) or not re.fullmatch(r"[A-Za-z0-9 -]{1,64}", data["sku"]):
            raise ValueError()
        if type(data["quantity"]) is not int or not 1 <= data["quantity"] <= 10000:
            raise ValueError()
    except (ValueError, TypeError):
        return response(400, error="invalid order")
    payload = json.dumps(data, sort_keys=True, separators=(",", ":"))
    digest = hashlib.sha256(payload.encode()).hexdigest()
    try:
        table.put_item(TableName=table_name, Item={"order_id":{"S":order_id},
            "payload":{"S":payload},"fingerprint":{"S":digest}},
            ConditionExpression="attribute_not_exists(order_id)")
    except ClientError as error:
        if error.response["Error"]["Code"] != "ConditionalCheckFailedException":
            raise
        existing = read(order_id)
        if existing and existing["fingerprint"]["S"] == digest:
            return response(200, result="retry", fingerprint=digest)
        return response(409, result="conflict")
    return response(201, result="created", fingerprint=digest)
