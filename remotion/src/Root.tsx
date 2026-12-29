import React from "react";
import { Composition, registerRoot } from "remotion";
import { IslandsDemo } from "./v0.1/IslandsDemo";
import * as demo from "./v0.1/timeline";
import { IslandsRelease } from "./v0.2/IslandsRelease";
import * as release from "./v0.2/timing";

// One folder per film, with its own MAKING.md. Start with ../README.md.
export const RemotionRoot: React.FC = () => {
  return (
    <>
      <Composition
        id="IslandsDemo"
        component={IslandsDemo}
        durationInFrames={demo.TOTAL_FRAMES}
        fps={demo.FPS}
        width={2940}
        height={1260}
      />
      <Composition
        id="IslandsRelease"
        component={IslandsRelease}
        durationInFrames={release.releaseFrames}
        fps={release.FPS}
        width={release.WIDTH}
        height={release.HEIGHT}
      />
    </>
  );
};

registerRoot(RemotionRoot);
