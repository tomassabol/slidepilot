import { App, CfnOutput, Stack, aws_bedrockagentcore as core, aws_iam as iam, aws_s3_assets as s3 } from "aws-cdk-lib";
import { buildSync } from "esbuild";
import { join } from "node:path";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";

const app = new App();
const stack = new Stack(app, "SlidePilot");
const { region, account, partition } = stack;
const arn = (service: string, resource: string) =>
  `arn:${partition}:${service}:${region}:${account}:${resource}`;
const model = "amazon.nova-micro-v1:0";
const profile = "eu." + model;
const dir = mkdtempSync(join(tmpdir(), "slidepilot-"));
try {
  buildSync({
    entryPoints: [join(__dirname, "../../runtime/src/cloud.ts")],
    bundle: true, outfile: join(dir, "app.js"), platform: "node", target: "node22",
    format: "cjs", external: ["bufferutil", "utf-8-validate"]
  });
  const code = new s3.Asset(stack, "Code", { path: dir });
  const statement = (actions: string[], resources: string[]) => new iam.PolicyStatement({actions, resources});
  const role = new iam.Role(stack, "RuntimeRole", {
    assumedBy: new iam.ServicePrincipal("bedrock-agentcore.amazonaws.com", {
      conditions: {StringEquals: {"aws:SourceAccount": account},
                   ArnLike: {"aws:SourceArn": arn("bedrock-agentcore", "runtime/*")}}
    }),
    inlinePolicies: {
      RuntimeAccess: new iam.PolicyDocument({statements: [
        statement(["s3:GetObject"], [code.bucket.arnForObjects(code.s3ObjectKey)]),
        statement(["transcribe:StartStreamTranscription"], ["*"]),
        statement(["bedrock:InvokeModel"], [arn("bedrock", "inference-profile/" + profile),
          ...["eu-west-3","eu-west-1","eu-central-1","eu-north-1"].map(r =>
            `arn:${partition}:bedrock:${r}::foundation-model/${model}`)]),
        statement(["logs:CreateLogGroup", "logs:CreateLogStream", "logs:PutLogEvents", "logs:DescribeLogStreams"],
          [arn("logs","log-group:/aws/bedrock-agentcore/runtimes/SlidePilot*")])
      ]})
    }
  });
  const runtime = new core.CfnRuntime(stack, "Runtime", {
    agentRuntimeName: "SlidePilot", roleArn: role.roleArn,
    agentRuntimeArtifact: { codeConfiguration: {
      runtime: "NODE_22", entryPoint: ["app.js"],
      code: {s3: {bucket: code.s3BucketName, prefix: code.s3ObjectKey}}
    }},
    networkConfiguration: { networkMode: "PUBLIC" },
    environmentVariables: { BEDROCK_MODEL_ID: profile },
    lifecycleConfiguration: { idleRuntimeSessionTimeout: 120, maxLifetime: 7200 }
  });
  new CfnOutput(stack, "RuntimeArn", { value: runtime.attrAgentRuntimeArn });
  app.synth();
} finally {
  rmSync(dir, {recursive: true, force: true});
}
