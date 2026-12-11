import { CfnOutput, Stack } from "aws-cdk-lib";
import type { Construct } from "constructs";
import { AgentRuntime } from "../constructs/agent-runtime";
import { RuntimeCode } from "../constructs/runtime-code";
import { RuntimeRole } from "../constructs/runtime-role";

export class SlidePilotStack extends Stack {
  constructor(scope: Construct, id: string) {
    super(scope, id);

    const name = "SlidePilot";
    const code = new RuntimeCode(this, "Code");
    const execution = new RuntimeRole(this, "RuntimeRole", { name, objectArn: code.objectArn });
    const runtime = new AgentRuntime(this, "Runtime", {
      name,
      artifact: code.artifact,
      role: execution.role,
    });

    new CfnOutput(this, "RuntimeArn", { value: runtime.arn });
  }
}
