# Multi-Region Active-Active Architecture and Failover Testing on AWS

[![Multi-Region Active-Active Architecture and Failover Testing on AWS](docs/diagrams/architecture.png)](docs/diagrams/architecture.svg)

[View SVG](docs/diagrams/architecture.svg) · [Download PNG](docs/diagrams/architecture.png) · [Edit in draw.io](docs/diagrams/architecture.drawio)

## The Business Problem

A regional API fault should be distinguishable from incomplete replication, DNS caching or a failed client login.

## What Was Built

API Gateway → Lambda → DynamoDB global table → Regional probes. The diagram follows the implementation and verification sequence.

**Terraform source**

1. **Package the application.** From the repository root, run `python -m zipfile -c terraform/handler.zip app/handler.py`. Lambda expects [handler.py](app/handler.py) at the root of the archive.
2. **Prepare the regions.** The [regional deployment](terraform/main.tf) takes your sandbox account ID. Protect its state because it holds a generated Cognito client secret. After deployment, run `terraform -chdir=terraform output api_ids`.
3. **Prepare optional DNS.** Pass the IDs as `ohio_api_id` and `virginia_api_id` to the [DNS configuration](terraform-dns/main.tf), using a separate state and a dedicated child zone. Create the child zone first, publish its assigned name servers in the parent zone, and verify delegation before waiting for certificate validation.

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

Set `PRIMARY_HEALTH_URL` to the Ohio endpoint ending in `/health` and `SECONDARY_HEALTH_URL` to the Northern Virginia endpoint ending in `/health`. In Bash, the baseline expects HTTP 200 from both. During the Ohio withdrawal drill, set `EXPECTED_OHIO_STATUS=503`, then reset it to 200 for recovery. A timeout or unexpected response fails the check.

```bash
(
  check_region() {
    local status
    status=$(curl --silent --show-error --max-time 10 --output /dev/null \
      --write-out '%{http_code}' "$2") || return 1
    printf '%s returned %s (expected %s)\n' "$1" "$status" "$3"
    [[ "$status" == "$3" ]]
  }
  result=0
  check_region Ohio "${PRIMARY_HEALTH_URL:?Set the Ohio health URL}" "${EXPECTED_OHIO_STATUS:-200}" || result=1
  check_region Virginia "${SECONDARY_HEALTH_URL:?Set the Virginia health URL}" 200 || result=1
  exit "$result"
)
```

## Proof It Works

Both regional APIs used the same Lambda package with separate execution roles. The drill measured the two regional URLs directly. The probes used the public health route. Check an authorized order request separately to verify token issuance and API permissions.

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

Remove dedicated APIs, replica resources and identity fixtures after verification. The APIs and table replicas use Ohio and Northern Virginia. The shared Cognito issuer uses Oregon. Include all three regions in cleanup, and account for the issuer dependency when assessing whether clients can obtain new tokens during an outage.
