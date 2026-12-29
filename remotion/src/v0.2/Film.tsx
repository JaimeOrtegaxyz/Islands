import React from "react";
import { H, rounded, slimBand, tabsBand, toolbar, W } from "./apps";
import { Artwork, Night } from "./Artwork";
import { AppWindow, Cursor, Markers, Material, stackAt, Switcher } from "./Interface";
import { EndCard, Keys, Opening } from "./Stage";
import { edit, HEIGHT, mix, opening, progress, snap, WIDTH } from "./timing";

// The camera sees one desktop. Neither the windows nor their content
// receive the camera transform or viewport dimensions.
const centre = (zoom: number, top = (HEIGHT - H * zoom) / 2) => ({
  x: (WIDTH - W * zoom) / 2,
  y: top,
  zoom,
});
const wide = centre(1.59);
const tabs = centre(3.24, 58);
const keys = { x: 205, y: 96, zoom: 2.22 };
const comparison = centre(3.15, 204);
const switcher = { ...comparison, y: 58 };
const closing = centre(5.45, -5.45 * (slimBand + toolbar + 31));

const moves = [
  [edit.pushToTabs, tabs],
  [edit.pullToKeys, keys],
  [edit.compare, comparison],
  [edit.lowerCamera, switcher],
  [edit.intoArt, closing],
] as const;

const camera = (frame: number) => {
  let start = wide;
  for (const [range, end] of moves) {
    if (frame < range[0]) return start;
    if (frame < range[1]) {
      const t = progress(frame, range);
      return {
        x: mix(start.x, end.x, t),
        y: mix(start.y, end.y, t),
        zoom: mix(start.zoom, end.zoom, t),
      };
    }
    start = end;
  }
  return start;
};

type Shot = { frame: number };

const Workspace: React.FC<Shot> = ({ frame }) => {
  const { x, y, zoom } = camera(frame);
  const night = progress(frame, edit.moonlight);
  const stack = stackAt(frame);
  const front = stack.order[stack.index];
  const shell = progress(frame, edit.shellIn, snap);
  const radio = progress(frame, edit.radioIn, snap);
  const slim = progress(frame, edit.changeStyle);
  const band = shell * mix(tabsBand, slimBand, slim);
  const spacing = W + 18;
  const markers = stack.order.length > 1 && <Markers frame={frame} stack={stack} slim={slim} />;
  return (
    <g id="desktop" transform={`translate(${x} ${y}) scale(${zoom})`}>
      {frame < edit.intoArt[1] && (
        <g transform={`scale(${1 / wide.zoom}) translate(${-wide.x} ${-wide.y})`}>
          {night < 1 && <Artwork name="desktop" width={WIDTH} height={HEIGHT} />}
          {night > 0 && (
            <g opacity={night}>
              <Night />
            </g>
          )}
        </g>
      )}
      {/* Keep all three windows registered. Only arriving windows overlap. */}
      <AppWindow
        frame={frame}
        night={night}
        app="sketchbook"
        x={0}
        band={band}
        visible={front === "sketchbook"}
      />
      <AppWindow
        frame={frame}
        night={night}
        app="shell"
        x={-spacing * (1 - shell)}
        band={band}
        visible={shell < 1 || front === "shell"}
      />
      {/* The incoming player passes in front of the two-window strip. */}
      {radio < 1 && markers}
      <AppWindow
        frame={frame}
        night={night}
        app="radio"
        x={spacing * (1 - radio)}
        band={band * radio}
        visible={radio < 1 || front === "radio"}
      />
      {radio === 1 && markers}
      <Switcher frame={frame} stack={stack} />
      <Cursor frame={frame} />
    </g>
  );
};

const StyleLabel: React.FC<Shot> = ({ frame }) => {
  if (frame < edit.labelsIn[0] || frame >= edit.labelsOut[1]) return null;
  const slim = progress(frame, edit.changeStyle);
  const reveal = progress(frame, edit.labelsIn) - progress(frame, edit.labelsOut);
  return (
    <text
      x={WIDTH / 2}
      y="144"
      fill="#fffef6"
      fontFamily={rounded}
      textAnchor="middle"
      opacity={reveal * Math.abs(1 - 2 * slim)}
      fontWeight="700"
      fontSize="111"
    >
      {slim < 0.5 ? "Tabs" : "Slim"}
    </text>
  );
};

export const Film: React.FC<Shot> = ({ frame }) => {
  return (
    <svg
      xmlns="http://www.w3.org/2000/svg"
      xmlnsXlink="http://www.w3.org/1999/xlink"
      width={WIDTH}
      height={HEIGHT}
      viewBox={`0 0 ${WIDTH} ${HEIGHT}`}
    >
      <Material />
      {frame > opening.reveal[0] && <Workspace frame={Math.max(frame, 0)} />}
      <Keys frame={frame} />
      <StyleLabel frame={frame} />
      {frame >= edit.title[0] && <EndCard frame={frame} />}
      {frame < opening.reveal[1] && <Opening frame={frame} />}
    </svg>
  );
};
