import { App } from "aws-cdk-lib";
import { SlidePilotStack } from "./stacks/slide-pilot-stack";

const app = new App();
new SlidePilotStack(app, "SlidePilot");
app.synth();
