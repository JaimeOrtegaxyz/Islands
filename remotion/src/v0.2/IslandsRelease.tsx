import React from "react";
import { AbsoluteFill, Html5Audio, Sequence, staticFile, useCurrentFrame } from "remotion";
import { ensureQuicksand } from "../fonts";
import { PreloadArt } from "./Artwork";
import { Film } from "./Film";
import { effectFrames, music, musicVolume, opening, sounds } from "./timing";

export const IslandsRelease: React.FC = () => {
  ensureQuicksand();
  const frame = useCurrentFrame();

  return (
    <AbsoluteFill>
      <PreloadArt />
      <Film frame={frame - opening.frames} />
      <Html5Audio
        src={staticFile(music.file)}
        trimBefore={music.trimBefore}
        volume={musicVolume(frame)}
      />
      <Sequence from={opening.frames} layout="none">
        {sounds.map(({ from, file, gain }) => (
          <Sequence key={from} from={from} durationInFrames={effectFrames} layout="none">
            <Html5Audio src={staticFile(file)} volume={gain} />
          </Sequence>
        ))}
      </Sequence>
    </AbsoluteFill>
  );
};
