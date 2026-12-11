import type { Stack } from "aws-cdk-lib";

const model = "amazon.nova-micro-v1:0";
const destinations = ["eu-west-3", "eu-west-1", "eu-central-1", "eu-north-1"];
export const profileId = `eu.${model}`;

export function inferenceResources(stack: Stack) {
  return [
    stack.formatArn({ service: "bedrock", resource: "inference-profile", resourceName: profileId }),
    ...destinations.map((region) =>
      stack.formatArn({
        service: "bedrock",
        region,
        account: "",
        resource: "foundation-model",
        resourceName: model,
      }),
    ),
  ];
}
