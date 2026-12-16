# Multi-Region Active-Active Architecture and Failover Testing on AWS

[![Multi-Region Active-Active Architecture and Failover Testing on AWS](docs/diagrams/architecture.png)](docs/diagrams/architecture.svg)

[View SVG](docs/diagrams/architecture.svg) · [Download PNG](docs/diagrams/architecture.png) · [Edit in draw.io](docs/diagrams/architecture.drawio)

## The Business Problem

A regional API fault should be distinguishable from incomplete replication, DNS caching or a failed client login.

## What Was Built

API Gateway → Lambda → DynamoDB global table → Regional probes. The diagram follows the implementation and verification sequence.

**Terraform source.** The [regional deployment](terraform/main.tf) uses the [Lambda handler](app/handler.py). From the repository root, run `python -m zipfile -c terraform/handler.zip app/handler.py` before planning. Supply your sandbox account ID and protect the local state, which holds a generated client secret. The [optional DNS configuration](terraform-dns/main.tf) takes the two API IDs and a dedicated child zone. Certificate validation requires delegation from the parent zone. The recorded exercise verified direct regional endpoints; public DNS failover remains unverified.

## Tools Used and What They Do

| Component | Responsibility |
| --- | --- |
| API Gateway | Serve a regional HTTP endpoint. |
| Lambda | Use regional execution roles. |
| DynamoDB global table | Read and write a local replica. |
| Regional probes | Verify responses and recovery. |

## Step by Step

### Step 1 — Prepare the test

Deploy the same handler behind two regional APIs and attach each to its local table replica. Use separate authorization scopes for reading and writing orders.

### Step 2 — Implement the control

Write a fictional order and verify it through the other region after replication. Record the serving region, response status and observed latency.

### Step 3 — Verify the outcome

Exercise a controlled regional fault and verify the alternate endpoint and recovery. Report resolver behavior separately from direct regional calls.

## Verification Command

Set the URLs to the two direct regional health endpoints. Compare the HTTP status from each; testing regional URLs bypasses the shared DNS name.

```bash
for url in "$PRIMARY_HEALTH_URL" "$SECONDARY_HEALTH_URL"; do
  curl --silent --show-error --output /dev/null --write-out '%{http_code}\n' "$url"
done
```

## Proof It Works

Both regional APIs used the same Lambda package with separate execution roles. The recorded fault and alternate-region response are distinct from the unsaved DNS form example. The shared public DNS alias remained hypothetical.

During the simulated application fault, six direct probes to the affected region returned 503 and all six corresponding alternate-region probes returned 200. In a separate collision both regions acknowledged different values with 201; replication converged on one value. This demonstrates regional availability and a write conflict, while public DNS failover remained unmeasured.

## Troubleshooting Lessons

A healthy regional endpoint alone cannot establish automatic public DNS failover. Separate DNS resolution, token validity, replication and service health in the evidence.

## Scope and Closeout

The regional APIs, replica table, test identity resources and hosted zone were subsequently removed. The saved measurements apply to the regional endpoints.

## Scaling and Tradeoffs

Local writes improve regional availability, but concurrent updates to the same order can both be acknowledged before one value wins. Decide which operations can tolerate that outcome.

Measure cross-region replication lag and conflict frequency under representative writes. For irreversible actions such as fulfillment, define who owns the write and how retries avoid duplicate side effects.

## Before Production

Exercise the delegated shared hostname with real resolver behavior and authenticated clients. During failover and failback, reconcile acknowledged orders and side effects alongside HTTP availability.

## Cost and Cleanup

Remove dedicated APIs, replica resources and identity fixtures after verification. Confirm dependencies in both regions before changing any shared DNS.
