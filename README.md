# Cloudtronix — self-managed Kubernetes capstone

This is a deployment starter, not a certified production environment. It assumes an existing kubeadm cluster on EC2, Linux/amd64, containerd, working DNS, a NetworkPolicy-capable CNI (e.g. Calico), and a separate control plane. Two workers are configured: frontend and backend share worker 1, while PostgreSQL uses worker 2; none of the three tiers is node-failure tolerant. No AWS resources have been created.

## 1. Architecture and AWS network

Example region: ap-south-1. Replace example domain `app.example.com` everywhere with your real DNS name. Use a VPC CIDR that does not overlap your network, Kubernetes Pod or Service CIDRs. Example Pod CIDR 192.168.0.0/16, Service CIDR 172.20.0.0/16 (must match existing cluster, do not change casually).

| Node | Private IP | Subnet CIDR | Workload |
|---|---|---|---|
| Control plane | 10.0.0.4 | 10.0.0.0/20 | Kubernetes API |
| k8s-worker-01 | 10.0.160.4 | 10.0.160.0/20 | Frontend, backend and migration Jobs |
| k8s-worker-02 | 10.0.128.4 | 10.0.128.0/20 | PostgreSQL and EBS |

Each IP belongs to its subnet, and these subnet CIDRs do not overlap. Confirm the actual VPC CIDR(s) contain all three. Keep the existing non-overlapping Kubernetes Pod and Service CIDRs; these node subnet ranges do not replace them.

Subnet IDs, availability zones, public ALB subnets and route tables have not been supplied. Use actual values. The old example public subnets 10.0.1.0/24 and 10.0.2.0/24 overlap your control-plane subnet and must not be created alongside it. The ALB needs separate non-overlapping public subnets in two availability zones. Private CI/CD runners need routing and security-group access to https://10.0.0.4:6443. Pipeline DeploySubnets parameters take subnet IDs, not CIDRs.
Public route tables: 0.0.0.0/0 -> IGW. App/control private route tables: 0.0.0.0/0 -> same-AZ NAT gateway. DB route table: NAT for package/image pulls or controlled private endpoints; no IGW route. One NAT is a cost-saving lab compromise; two remove an AZ dependency. Enable DNS support and hostnames. Use S3 gateway and ECR API/DKR, Secrets Manager, STS and SSM interface endpoints where appropriate; NAT still needed for public base images, packages and kubectl downloads unless mirrored. No EC2 public IP. Admin access via SSM Session Manager. Enforce IMDSv2, EBS encryption, and restrict pod access to instance metadata. Use AWS Budget alerts before creating resources.

Security groups (stateful; source SG preferred):

| Destination | Inbound | Source |
|---|---|---|
| ALB | TCP 443 and 80 (redirect) | Internet |
| Frontend | TCP 30080 | ALB SG |
| Backend | TCP 30800 | ALB SG |
| Control plane | TCP 6443 | worker, private deploy SG, authorized admin SG |
| All nodes | TCP 10250 | control-plane SG (and metrics components as required) |
| Nodes | CNI-specific overlay/health ports | cluster node SG only |
| Control plane HA | TCP 2379-2380 | control-plane SG only, never Internet |

For Calico VXLAN, allow UDP 4789 between nodes; for other modes follow the actual CNI documentation. Allow required control-plane/worker communications; Pod PostgreSQL traffic is governed by the CNI and NetworkPolicy, not public SG rules. No public 22/5432/6443/NodePorts. DB worker should have no ALB inbound rule. CodeBuild deploy SG needs outbound API 6443 and HTTPS to AWS APIs / download host. If hardening outbound, account for DNS, package mirrors and CNI. Enable VPC Flow Logs and ALB logs. Avoid overlapping CIDRs.

Traffic: Route53 -> public ALB HTTPS -> frontend NodePort 30080 or backend NodePort 30800 -> selected Pods -> PostgreSQL ClusterIP 5432 -> encrypted gp3 PVC. ALB-to-pod HTTP is a deliberate TLS termination compromise inside private subnets; for end-to-end encryption add authenticated service TLS or a mesh. Public clients never use Kubernetes service DNS or localhost.

## 2. Existing cluster prerequisites

Verify `kubectl get nodes -o wide`, `kubectl get pods -A`, `kubectl version`, `kubectl get csidrivers`, `kubectl get sc`. If the cluster uses a custom DNS suffix, change DB_HOST and all certificate SANs. Ensure control-plane endpoint is private, stable and covered by API certificate SAN. Use kubeadm supported releases, matching CNI/CSI and kubelet versions; upgrade before unsupported versions. Do not blindly reinstall existing cluster networking. If external cloud provider is used, install its matching CCM and confirm provider IDs and node topology labels. AWS EBS CSI driver requires node IDs, region/AZ discovery, controller EC2 API permissions and healthy controller/node DaemonSet. Install compatible pinned versions using official docs, test a disposable PVC before database. On self-managed EC2 use a narrowly scoped CSI IAM identity; instance profile fallback grants permissions to the node and is weaker than workload-scoped identity. Do not assume EKS Pod Identity or EKS add-ons exist on kubeadm.

References:
- https://github.com/kubernetes-sigs/aws-ebs-csi-driver/blob/master/docs/install.md
- https://cloud-provider-aws.sigs.k8s.io/getting_started/
- https://cloud-provider-aws.sigs.k8s.io/credential_provider/
- https://kubernetes.io/docs/tasks/administer-cluster/kubelet-credential-provider/

Each worker pulling private ECR images needs its own EC2 IAM instance profile with ECR read permissions (`ecr:GetAuthorizationToken` on *, `ecr:BatchGetImage`, `ecr:GetDownloadUrlForLayer`, `ecr:BatchCheckLayerAvailability` on repository ARNs). Install matching `ecr-credential-provider` binary on each node, root-owned 0755, e.g. `/usr/local/lib/kubelet/credential-providers/ecr-credential-provider`. Configure kubelet flags `--image-credential-provider-bin-dir=/usr/local/lib/kubelet/credential-providers --image-credential-provider-config=/etc/kubernetes/ecr-credential-provider.yaml` using kubeadm's distro-specific kubelet drop-in/extra args. Example config:

```yaml
apiVersion: kubelet.config.k8s.io/v1
kind: CredentialProviderConfig
providers:
- name: ecr-credential-provider
  matchImages: ['*.dkr.ecr.*.amazonaws.com']
  defaultCacheDuration: 10h
  apiVersion: credentialprovider.kubelet.k8s.io/v1
```

Verify flags and credential-provider version; restart kubelet one node at a time. Test pulling a private ECR image via a Pod. Do not use static ECR tokens (expire) as a long-term pull solution. Mirror PostgreSQL/base images to controlled registry in real production.

## 3. Kubernetes bootstrap (administrator; from bundle root)
### When and where to run these commands

Run the bootstrap command block below **before starting either application pipeline**, from the **control-plane node (10.0.0.4)**. Run it from the repository root with an administrator kubeconfig and the required tools available. Do not execute it separately on worker 1 or worker 2: kubectl submits instructions to the cluster, and Kubernetes schedules Pods using the configured workload labels.

Follow this initial deployment order:

1. Confirm both workers are Ready, cluster networking works, the EBS CSI driver is healthy, and the ECR kubelet credential provider is configured on application workers (see section 2).
2. Edit `my-django-app/k8s/configmap.yaml` with your actual application domain.
3. Run the bootstrap block below from the control plane. It creates the namespace, storage configuration, secrets, PostgreSQL, network policies, pipeline RBAC and application Services/PDBs.
4. Confirm PostgreSQL is ready and its PVC is `Bound` before proceeding.
5. Create the frontend and backend CI kubeconfigs using `infrastructure/scripts/create-ci-kubeconfig.sh` and store them in Secrets Manager, following section 5. Complete the pipeline prerequisites there before starting a pipeline.
6. Run the backend pipeline first: it runs database migrations and then deploys Django.
7. Run the frontend pipeline to deploy React. Complete the ALB and DNS setup in section 4 for browser access.

| Component | Execution location |
|---|---|
| Bootstrap commands and `bootstrap-secrets.sh` | Control plane, run by the administrator |
| `create-ci-kubeconfig.sh` | Control plane, run by the administrator |
| Pipeline build and deploy scripts | AWS CodeBuild |
| Frontend, backend and migration Pods | `k8s-worker-01` (10.0.160.4) |
| PostgreSQL Pod | `k8s-worker-02` (10.0.128.4) |

Treat bootstrap as initial cluster setup, not a step in every pipeline run. Do not rerun `bootstrap-secrets.sh` for routine releases or password rotation; follow the coordinated rotation guidance below. Frontend/backend Pods will not appear until their pipelines deploy them, which is expected after bootstrap alone.

### Bootstrap commands

Keep the existing hostnames: `k8s-worker-01` (10.0.160.4) runs frontend, backend and migration Jobs; `k8s-worker-02` (10.0.128.4) runs PostgreSQL. Confirm these registered Kubernetes node names with `kubectl get nodes -o wide` before running the commands below. The manifests select `workload` labels, not hostnames; applying these labels connects the existing node names to their workloads without renaming either node. Verify worker 1 has capacity for both Deployments, rollout surge Pods and migration Jobs. For an existing PostgreSQL volume, verify worker 2 is in the volume availability zone before changing placement. Verify label and taint effects on system add-ons before applying. Leave existing control plane tainted.

```bash
kubectl label node k8s-worker-01 workload=application --overwrite
kubectl label node k8s-worker-02 workload=database --overwrite
kubectl taint node k8s-worker-02 dedicated=database:NoSchedule --overwrite
kubectl apply -f infrastructure/k8s/00-namespace.yaml
kubectl apply -f infrastructure/k8s/10-storage.yaml
bash infrastructure/scripts/bootstrap-secrets.sh
# First edit my-django-app/k8s/configmap.yaml with real domain.
kubectl apply -f my-django-app/k8s/configmap.yaml
kubectl apply -f infrastructure/k8s/20-postgres.yaml
kubectl apply -f infrastructure/k8s/30-networkpolicy.yaml
kubectl apply -f infrastructure/k8s/40-rbac-frontend.yaml
kubectl apply -f infrastructure/k8s/40-rbac-backend.yaml
kubectl apply -f my-react-app/k8s/service.yaml -f my-react-app/k8s/pdb.yaml
kubectl apply -f my-django-app/k8s/service.yaml -f my-django-app/k8s/pdb.yaml
kubectl -n capstone-prod rollout status statefulset/postgresql --timeout=600s
kubectl -n capstone-prod get pods,pvc,svc -o wide
```

No plaintext credentials are packaged. The password from the request must be rotated if ever used. Script creates separate postgres bootstrap password and dbadmin non-superuser application role password, Django secret key, TLS certificate and CA. Secrets are base64 not encrypted by default: configure kube-apiserver encryption at rest (prefer KMS v2 supported plugin; alternatively aescbc with secure key storage/rotation), encrypt etcd backups and restrict secret RBAC. Do not use `kubectl get secret -o yaml` in logs. Bootstrap is only for new empty DB volume; changing Secret does not change existing database role password. For rotation coordinate SQL ALTER ROLE, Secret update, rollout; never simply delete the PVC. CA private key is discarded by bootstrap, so renew by planned coordinated CA replacement before 180-day leaf expiry; production should use managed PKI/cert-manager with protected CA. DB SSL mode verify-full verifies encryption and hostname. DNS hostname in cert and config must agree. Database volume stays in one AZ and Retain prevents automatic deletion; manually recover/reattach in same AZ, or restore snapshot to another AZ.

## 4. AWS ALB (manual setup; no AWS Load Balancer Controller required)

Create internet-facing ALB in two public subnets, associate ALB SG, select ACM certificate for your domain (DNS validation). HTTP 80 redirects to HTTPS 443. Configure host condition for the real domain, paths as below; default action fixed 404 to reject unknown Host. Target type instance, same VPC, HTTP. Register worker 1 (10.0.160.4) in both target groups, on ports 30080 and 30800 respectively. Set FRONTEND_INSTANCE and BACKEND_INSTANCE to the same worker 1 EC2 instance ID. Allow both NodePorts from the ALB SG on worker 1. Enable its AZ on the ALB; the ALB still requires two public-subnet AZs. `externalTrafficPolicy: Local` means only nodes with ready local endpoints should be registered.

| Priority | Host/path | Action |
|---|---|---|
| 10 | domain + /admin or /admin/* | fixed 403 (enable via trusted IP/VPN policy if required) |
| 20 | domain + /api/* or /static/* | backend target group TCP 30800, health `/readyz` |
| 30 | domain + /* | frontend target group TCP 30080, health `/healthz` |
| Default | all other hosts | fixed 404 |

Health check HTTP, traffic port, matcher 200, interval 15s, timeout 5s, healthy/unhealthy thresholds 2/3. ALB uses IP Host on checks: fixed health endpoints intentionally bypass Django host validation; normal requests use the strict host list. Set target deregistration delay ~30s and verify during updates. Attach WAF managed rules and rate rules for auth endpoints (test in count mode first). Route 53 alias A/AAAA if dualstack to ALB. Don't expose Django admin publicly. ALB handles HTTP/HTTPS only, not PostgreSQL.

Optional CLI for target groups (after VPC/SG/subnet creation):
```bash
export AWS_REGION=ap-south-1 VPC_ID=vpc-REPLACE FRONTEND_INSTANCE=i-REPLACE BACKEND_INSTANCE=i-REPLACE
FE_TG=$(aws elbv2 create-target-group --region "$AWS_REGION" --name capstone-fe --protocol HTTP --port 30080 --vpc-id "$VPC_ID" --target-type instance --health-check-path /healthz --matcher HttpCode=200 --query 'TargetGroups[0].TargetGroupArn' --output text)
BE_TG=$(aws elbv2 create-target-group --region "$AWS_REGION" --name capstone-be --protocol HTTP --port 30800 --vpc-id "$VPC_ID" --target-type instance --health-check-path /readyz --matcher HttpCode=200 --query 'TargetGroups[0].TargetGroupArn' --output text)
aws elbv2 register-targets --region "$AWS_REGION" --target-group-arn "$FE_TG" --targets Id="$FRONTEND_INSTANCE"
aws elbv2 register-targets --region "$AWS_REGION" --target-group-arn "$BE_TG" --targets Id="$BACKEND_INSTANCE"
```
For ALB replacement or node scaling automate registration using Auto Scaling Groups or install a compatible AWS Load Balancer Controller with self-managed IAM and network integration. No Ingress resource is needed in this manual ALB design.

## 5. CI/CD — two independent pipelines

Each repo includes `aws/codepipeline.yml` CloudFormation, not a CodePipeline-native YAML buildspec. It references your existing ECR repo and creates a privileged build CodeBuild, a private nonprivileged deploy CodeBuild and a V2 QUEUED pipeline. Source -> build/test -> ECR immutable tag/digest -> manual approval -> deployment. Backend runs one migration Job before Deployment; it uses the exact same image digest. The two pipelines do not coordinate API compatibility; release backend first for this initial capstone and maintain backwards-compatible API/schema changes. Keep historical image digests for rollback; configure ECR lifecycle only after accounting for deployed and rollback versions. Verify tag immutability and scanning on your externally managed ECR repositories; the pipeline templates do not configure those settings. Scan review is manual, not an automated vulnerability gate. Add a pinned Trivy/Inspector gate later.

Prerequisites: Create GitHub connection (AWS CodeConnections, status AVAILABLE), S3 artifact bucket (block public access, encryption, versioning, TLS policy), three separate IAM roles per pipeline, private CodeBuild deployment subnets and SG. Role trust service: `codepipeline.amazonaws.com` or `codebuild.amazonaws.com` respectively. Scope permissions:

- Pipeline: `codeconnections:UseConnection` and legacy `codestar-connections:UseConnection` as applicable to connection ARN, S3 Get/PutObject/GetObjectVersion plus bucket metadata, `codebuild:StartBuild`, `codebuild:BatchGetBuilds` for two projects. KMS grant if using CMK.
- Build: CloudWatch Logs create group/stream/put events, artifact S3 access, ECR GetAuthorizationToken (*) and repo-scoped upload/layer/push/describe permissions (`BatchCheckLayerAvailability`, `InitiateLayerUpload`, `UploadLayerPart`, `CompleteLayerUpload`, `PutImage`, `DescribeImages`, `BatchGetImage`, `GetDownloadUrlForLayer`). No cluster credentials.
- Deploy: CloudWatch Logs, S3 GetObject and bucket metadata, `secretsmanager:GetSecretValue` only for its own kubeconfig ARN, KMS decrypt if CMK, CodeBuild VPC ENI permissions (Create/Delete/DescribeNetworkInterface, DescribeSubnets/SecurityGroups/Vpcs/DhcpOptions, CreateNetworkInterfacePermission constrained to CodeBuild and deploy subnet). No ECR push. AWS CloudFormation deployer separately needs iam:PassRole on these roles. See https://docs.aws.amazon.com/codebuild/latest/userguide/vpc-support.html for exact VPC policy. IAM policies and AWS VPC/ALB creation are manual prerequisites, not provisioned by pipeline template.

Create two limited kubeconfigs (admin from control plane). Verify the API certificate includes IP SAN 10.0.0.4 and deploy runners can reach TCP 6443; do not disable TLS verification. Regenerate and update existing CI kubeconfig secrets if their endpoint differs:
```bash
umask 077
bash infrastructure/scripts/create-ci-kubeconfig.sh frontend https://10.0.0.4:6443 /etc/kubernetes/pki/ca.crt /tmp/frontend-kubeconfig
aws secretsmanager create-secret --name capstone/frontend/kubeconfig --secret-string file:///tmp/frontend-kubeconfig
rm -f /tmp/frontend-kubeconfig
bash infrastructure/scripts/create-ci-kubeconfig.sh backend https://10.0.0.4:6443 /etc/kubernetes/pki/ca.crt /tmp/backend-kubeconfig
aws secretsmanager create-secret --name capstone/backend/kubeconfig --secret-string file:///tmp/backend-kubeconfig
rm -f /tmp/backend-kubeconfig
```
Rotate seven-day (requested duration, check actual expiry) client certificates using same helper and `put-secret-value`; prefer short-lived automated auth/broker in production. No cluster-admin kubeconfig. RBAC permits workload creation which can indirectly access namespace secrets via mounted volumes; namespace RBAC alone is not strong tenant isolation. Use dedicated namespaces/roles and admission policy to restrict permitted image repos, service accounts, secret mounts and node selectors before production. Remove Deployment create permission after initial deploy if desired; jobs need admission controls. For an untrusted repository, restrict pipeline and protected branches.

Commit each app folder to its respective Git repo. Existing Azure files retained. Run separately for frontend and backend (set shell vars to actual values). The existing ECR repositories are referenced by parameters; do not recreate or import them into these pipeline stacks. If updating an older deployed stack, its previous Registry resource has DeletionPolicy: Retain and will remain outside stack management; keep its images available for rollback.
```bash
TIER=backend # repeat with frontend
REPO_DIR=my-django-app # my-react-app for frontend
aws cloudformation deploy --template-file "$REPO_DIR/aws/codepipeline.yml" \
  --stack-name "capstone-$TIER-pipeline" \
  --parameter-overrides Prefix="capstone-$TIER" RepositoryId="$GITHUB_REPOSITORY" Branch="$PROD_BRANCH" \
  ConnectionArn="$CONNECTION_ARN" ArtifactBucket="$ARTIFACT_BUCKET" \
  PipelineRoleArn="$PIPELINE_ROLE_ARN" BuildRoleArn="$BUILD_ROLE_ARN" DeployRoleArn="$DEPLOY_ROLE_ARN" \
  VpcId="$VPC_ID" DeploySubnets="$PRIVATE_SUBNET_A,$PRIVATE_SUBNET_B" \
  DeploySecurityGroup="$DEPLOY_SG" KubeconfigSecretArn="$CI_KUBECONFIG_ARN" KubectlVersion="$KUBECTL_VERSION"
```
Set kubectl version to a supported exact patch within one minor of API server. Verify regional compatibility of connection, bucket, VPC and pipeline; ECR is explicitly configured in us-east-1. Approve only after build, test, digest, scan review. Build uses public CodeBuild network; deploy runs in VPC with NAT/endpoint connectivity. No AWS resources are touched by this bundle until you execute commands.


### Existing project ECR repositories

| Application | Image repository URI |
|---|---|
| Frontend | `377521353317.dkr.ecr.us-east-1.amazonaws.com/dev/my-react-app` |
| Backend | `377521353317.dkr.ecr.us-east-1.amazonaws.com/dev/my-django-app` |

Both pipeline templates default to these repository names, registry account `377521353317` and ECR region `us-east-1`. Build login, push and digest lookup use ECR_REGION independently of the pipeline region. Deploy scripts consume the resulting digest URI automatically; keep IMAGE_PLACEHOLDER in the Kubernetes manifests. The earlier ap-south-1 network example does not change the ECR region. Keep the pipeline, connection, artifact bucket and deploy VPC configuration consistent with their actual region.

Scope each build role's repository permissions to its matching ARN: `arn:aws:ecr:us-east-1:377521353317:repository/dev/my-react-app` or `arn:aws:ecr:us-east-1:377521353317:repository/dev/my-django-app`. Worker pull permissions must cover both repositories. GetAuthorizationToken still uses Resource `*`. If build/worker identities belong to a different account, repository policies must also authorize them. Workers need network access to ECR in us-east-1 (local-region VPC endpoints alone do not provide that cross-region path).

Read-only verification with authorized AWS credentials:

```bash
aws ecr describe-repositories --region us-east-1 --registry-id 377521353317 \
  --repository-names dev/my-react-app dev/my-django-app
```
## 6. Validation and release checks

```bash
kubectl -n capstone-prod get deploy,sts,pods,svc,pvc -o wide
kubectl -n capstone-prod get endpointslices
kubectl -n capstone-prod get jobs
kubectl -n capstone-prod logs deployment/backend --tail=100
kubectl -n capstone-prod logs statefulset/postgresql --tail=100
kubectl -n capstone-prod exec deployment/backend -- python manage.py check --deploy
kubectl -n capstone-prod exec deployment/backend -- python manage.py shell -c 'from django.db import connection; c=connection.cursor(); c.execute("SELECT ssl FROM pg_stat_ssl WHERE pid=pg_backend_pid()"); print(c.fetchone())'
curl -fsS https://app.example.com/healthz
curl -fsS -o /dev/null https://app.example.com/
# Expect 401 for deliberately invalid login (not 404/502).
curl -sS -o /dev/null -w '%{http_code}\n' -H 'Content-Type: application/json' -d '{"username":"nonexistent-test-user","password":"invalid"}' https://app.example.com/api/login/
```
Expected: frontend/backend 2/2 available, PostgreSQL 1/1, PVC Bound, ALB target groups healthy, TLS query `(True,)`, invalid login 401. Test signup and login in browser using disposable test account; delete test account via authorized admin after testing. Existing React source stores JWTs in localStorage; before real public traffic redesign session/token storage with Secure HttpOnly SameSite cookies and CSRF, add auth rate limiting, email verification, reset, and unique email constraints. Original app has no complete refresh/revocation flow. The bundle adds Django password validation, static files, probes and proxy security settings, not a complete auth rewrite. Test dependency updates and pin reviewed package/base-image versions/digests; ranges/base tags in this starter need release pinning. PostgreSQL image uses official Debian UID/GID 999; verify before changing base image.

## 7. Rollback, backups, monitoring

```bash
kubectl -n capstone-prod rollout history deployment/backend
kubectl -n capstone-prod rollout undo deployment/backend
kubectl -n capstone-prod rollout status deployment/backend
# Repeat for frontend if needed.
```
Rollback application image does not undo migrations. Use expand/contract schema changes, backup, restoration test and a human decision before reversing DB migrations. For example administrator-initiated logical backup from authorized workstation with kubectl and AWS CLI, no credential printing:
```bash
umask 077
FILE="app_db-$(date -u +%Y%m%dT%H%M%SZ).dump"
kubectl -n capstone-prod exec statefulset/postgresql -- pg_dump -U postgres -d app_db -Fc > "$FILE"
pg_restore --list "$FILE" >/dev/null
aws s3 cp "$FILE" "s3://$BACKUP_BUCKET/postgresql/$FILE" --sse aws:kms
rm -f "$FILE"
```
Use an encrypted backup bucket, dedicated IAM, versioning, retention, cross-region replication where needed, and regularly restore into isolated test DB. Back up roles separately securely and automate with WAL archiving/pgBackRest or an operator for PITR. EBS snapshots complement logical backup, not a substitute for tested database-aware restore. Back up etcd, PKI and encryption keys to protected storage. Set RPO/RTO before launch. Monitor node health, pod restarts, deployment availability, ALB 5xx/latency, API latency, DB disk/locks/connections, backups, cert expiry and CI failures. Install Prometheus/Grafana/Alertmanager and CloudWatch logs/metrics agents using approved pinned charts. HPA is omitted intentionally: single node per tier limits scaling; add capacity first. PDBs can block single-node drain; plan maintenance windows. For actual HA, add 3 control planes with private API NLB, multiple workers per stateless tier with topology spread, and PostgreSQL operator/replicas across AZs or RDS Multi-AZ (preferred if allowed). Add network ingress controls with tested CNI behavior; baseline policy in this bundle protects DB and restricts backend egress only. Never delete namespace/PVC to roll back.

## 8. Troubleshooting
- Pending: inspect node selector, taints, available CPU/RAM, PVC AZ and CSI driver.
- ImagePullBackOff: verify ECR region, digest, node role, credential provider and outbound DNS/HTTPS.
- ALB 502/503: verify target health, SG, NodePort, ready local endpoints and service selectors.
- Django 400/redirect loop: verify allowed domain and ALB X-Forwarded-Proto, target access restrictions.
- Database failure: verify DNS, NetworkPolicy, correct DB role password, CA SAN, expiry, PVC and logs.
- CI Unauthorized: check private endpoint DNS/TLS, kubeconfig expiration and `kubectl auth can-i` using CI identity.
- CI migration fails: inspect Job logs, fix migration before approving retry; never blindly rerun destructive changes.

## 9. Scope and cleanup

Original ZIPs were inspected; .git metadata, node_modules, generated dist, local env/IDE files were excluded. Both original Azure pipelines are preserved. This bundle contains templates and scripts, not deployed AWS resources; no live Docker build, AWS CloudFormation deployment or Kubernetes end-to-end validation was performed. Run dry-run/server validation and integration tests on staging. For a temporary capstone use a separate namespace/cluster and confirm backups before removing ALB, NAT, EC2, retained EBS volumes/snapshots, ECR, pipelines and S3 resources; these can incur charges. Never run destructive cleanup against production.

Validation note: all YAML files parsed, new shell scripts passed bash -n, and Python source passed AST parsing. The original React Azure deploy.sh has CRLF line endings and fails bash -n on Linux as supplied; original Azure scripts were intentionally preserved and excluded from the new-script validation. Normalize line endings before reusing those legacy scripts.
