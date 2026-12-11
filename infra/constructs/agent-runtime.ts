import { Duration, aws_bedrockagentcore as core, type aws_iam as iam } from "aws-cdk-lib";
import { Construct } from "constructs";
import { profileId } from "../config/inference-profile";

interface AgentRuntimeProps {
  name: string;
  artifact: core.AgentRuntimeArtifact;
  role: iam.IRole;
}

export class AgentRuntime extends Construct {
  readonly arn: string;

  constructor(scope: Construct, id: string, { name, artifact, role }: AgentRuntimeProps) {
    super(scope, id);

    const runtime = new core.Runtime(this, "Default", {
      runtimeName: name,
      executionRole: role,
      agentRuntimeArtifact: artifact,
      environmentVariables: { BEDROCK_MODEL_ID: profileId },
      lifecycleConfiguration: {
        idleRuntimeSessionTimeout: Duration.minutes(2),
        maxLifetime: Duration.hours(2),
      },
    });

    // Preserve the deployed runtime's logical ID and service-selected protocol.
    const resource = runtime.node.defaultChild as core.CfnRuntime;
    resource.overrideLogicalId(id);
    resource.protocolConfiguration = undefined;
    this.arn = runtime.agentRuntimeArn;
  }
}
