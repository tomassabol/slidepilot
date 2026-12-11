import { createRuntime } from "./server.js";
import { bedrock } from "./aws.js";

const live = process.argv.includes("--aws");
const model = live ? process.env.BEDROCK_MODEL_ID : undefined;
if (live && (!model || !process.env.AWS_REGION)) throw Error("Set AWS_REGION and BEDROCK_MODEL_ID.");
const port = Number(process.env.PORT ?? 8080);
createRuntime(model ? bedrock(model) : undefined).listen(port, "127.0.0.1", () => {
  console.log("SlidePilot listening at ws://127.0.0.1:%d/ws (%s)", port, live ? "AWS mic enabled" : "local text only");
});
