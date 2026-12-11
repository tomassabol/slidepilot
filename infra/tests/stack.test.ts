import { App } from "aws-cdk-lib";
import { Template } from "aws-cdk-lib/assertions";
import assert from "node:assert/strict";
import { test } from "node:test";
import { SlidePilotStack } from "../stacks/slide-pilot-stack";

interface Statement {
  Action: string | string[];
  Resource: unknown;
  Effect: string;
}

interface InlinePolicy {
  PolicyDocument: { Statement: Statement[] };
}

const stack = new SlidePilotStack(new App({ autoSynth: false }), "SlidePilot");
const template = Template.fromStack(stack);
const runtime = template.findResources("AWS::BedrockAgentCore::Runtime").Runtime;

test("the existing runtime can be updated and discovered by the remote CLI", () => {
  assert.ok(runtime, "Changing the deployed runtime logical ID would replace the resource");
  template.resourceCountIs("AWS::BedrockAgentCore::Runtime", 1);
  template.hasOutput("RuntimeArn", { Value: { "Fn::GetAtt": ["Runtime", "AgentRuntimeArn"] } });
  assert.equal(runtime.Properties.AgentRuntimeName, "SlidePilot");
  assert.deepEqual(runtime.Properties.RoleArn, { "Fn::GetAtt": ["RuntimeRoleFD8790A4", "Arn"] });
});

test("the execution role only reads the bundled archive and can invoke the configured profile", () => {
  const role = template.findResources("AWS::IAM::Role").RuntimeRoleFD8790A4;
  template.resourceCountIs("AWS::IAM::Policy", 0);
  assert.equal(role.Properties.ManagedPolicyArns, undefined);
  const policies: InlinePolicy[] = role.Properties.Policies;
  const permissions = policies.flatMap((policy) => policy.PolicyDocument.Statement);
  const code = runtime.Properties.AgentRuntimeArtifact.CodeConfiguration;
  const profile = runtime.Properties.EnvironmentVariables.BEDROCK_MODEL_ID;
  assert.equal(code.Runtime, "NODE_22");
  assert.ok(code.Code.S3.Prefix.endsWith(".zip"));
  const actions = permissions.flatMap((statement) => statement.Action);
  assert.deepEqual(actions.sort(), [
    "bedrock:InvokeModel",
    "logs:CreateLogGroup",
    "logs:CreateLogStream",
    "logs:DescribeLogStreams",
    "logs:PutLogEvents",
    "s3:GetObject",
    "transcribe:StartStreamTranscription",
  ]);
  const resources = (action: string) => {
    const statement = permissions.find((entry) => [entry.Action].flat().includes(action));
    assert.equal(statement?.Effect, "Allow");
    return statement.Resource;
  };
  const { Bucket, Prefix } = code.Code.S3;
  assert.deepEqual(resources("s3:GetObject"), {
    "Fn::Join": ["", ["arn:", { Ref: "AWS::Partition" }, ":s3:::", Bucket, "/" + Prefix]],
  });
  assert.ok(JSON.stringify(resources("bedrock:InvokeModel")).includes("inference-profile/" + profile));
});
