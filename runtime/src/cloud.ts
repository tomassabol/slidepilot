import { createRuntime } from "./server.js";
import { bedrock } from "./aws.js";

const model = process.env.BEDROCK_MODEL_ID;
if (!model) throw Error("BEDROCK_MODEL_ID is required");
// Only the managed runtime entry point binds beyond loopback.
createRuntime(bedrock(model), undefined, true).listen(8080, "0.0.0.0");
