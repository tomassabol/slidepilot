import { aws_bedrockagentcore as core, aws_s3_assets as s3 } from "aws-cdk-lib";
import { Construct } from "constructs";
import { buildSync } from "esbuild";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

const entryPoint = "app.js";

export class RuntimeCode extends Construct {
  private readonly asset: s3.Asset;

  constructor(scope: Construct, id: string) {
    super(scope, id);

    const directory = mkdtempSync(join(tmpdir(), "slidepilot-"));
    try {
      buildSync({
        entryPoints: [join(__dirname, "../../../runtime/src/cloud.ts")],
        bundle: true,
        outfile: join(directory, entryPoint),
        platform: "node",
        target: "node22",
        format: "cjs",
        external: ["bufferutil", "utf-8-validate"],
      });
      this.asset = new s3.Asset(this, "Default", { path: directory });
    } finally {
      rmSync(directory, { recursive: true, force: true });
    }
  }

  get objectArn() {
    return this.asset.bucket.arnForObjects(this.asset.s3ObjectKey);
  }

  get artifact() {
    return core.AgentRuntimeArtifact.fromS3(
      { bucketName: this.asset.s3BucketName, objectKey: this.asset.s3ObjectKey },
      core.AgentCoreRuntime.NODE_22,
      [entryPoint],
    );
  }
}
