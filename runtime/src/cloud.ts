import { createRuntime } from "./server.js";
import { audioServices } from "./aws/services.js";

const model = process.env.BEDROCK_MODEL_ID;
if (!model) throw Error("BEDROCK_MODEL_ID is required");
// Only the managed runtime entry point binds beyond loopback.
createRuntime({ audio: audioServices(model), managed: true }).listen(8080, "0.0.0.0");
