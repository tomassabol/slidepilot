import { Stack, aws_iam as iam } from "aws-cdk-lib";
import { Construct } from "constructs";
import { inferenceResources } from "../config/inference-profile";

interface RuntimeRoleProps {
  name: string;
  objectArn: string;
}

export class RuntimeRole extends Construct {
  readonly role: iam.IRole;

  constructor(scope: Construct, id: string, { name, objectArn }: RuntimeRoleProps) {
    super(scope, id);

    const stack = Stack.of(this);
    const sourceArn = stack.formatArn({ service: "bedrock-agentcore", resource: "runtime/*" });
    const role = new iam.Role(this, "Default", {
      assumedBy: new iam.ServicePrincipal("bedrock-agentcore.amazonaws.com", {
        conditions: {
          StringEquals: { "aws:SourceAccount": stack.account },
          ArnLike: { "aws:SourceArn": sourceArn },
        },
      }),
      inlinePolicies: {
        RuntimeAccess: runtimeAccess(stack, name, objectArn),
      },
    });
    // AgentCore otherwise adds broad grants, including read access to the entire asset bucket.
    this.role = role.withoutPolicyUpdates();
  }
}

function runtimeAccess(stack: Stack, name: string, objectArn: string) {
  const logs = stack.formatArn({
    service: "logs",
    resource: `log-group:/aws/bedrock-agentcore/runtimes/${name}*`,
  });
  return new iam.PolicyDocument({
    statements: [
      new iam.PolicyStatement({ actions: ["s3:GetObject"], resources: [objectArn] }),
      new iam.PolicyStatement({ actions: ["transcribe:StartStreamTranscription"], resources: ["*"] }),
      new iam.PolicyStatement({ actions: ["bedrock:InvokeModel"], resources: inferenceResources(stack) }),
      new iam.PolicyStatement({
        actions: [
          "logs:CreateLogGroup",
          "logs:CreateLogStream",
          "logs:PutLogEvents",
          "logs:DescribeLogStreams",
        ],
        resources: [logs],
      }),
    ],
  });
}
