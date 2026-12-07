# Frontend Kubernetes deployment
See the shared infrastructure runbook first. Original Azure deployment files remain unchanged.
- `Dockerfile`: production image.
- `buildspec.yml`: build, smoke test, push immutable ECR image and publish digest artifact.
- `buildspec-deploy.yml`: private CodeBuild deployment stage.
- `aws/codepipeline.yml`: CloudFormation pipeline definition (existing IAM roles and networking required).
- `k8s/`: workload manifests. Apply Service and PDB once as cluster administrator; pipeline renders Deployment image by digest.
- Set repository branch explicitly (default main); deploy requires manual approval.
