import { bedrock } from "./bedrock.js";
import { TranscribeStream } from "./transcribe.js";

export function audioServices(modelId: string) {
  return { judge: bedrock(modelId), openStream: () => new TranscribeStream() };
}
