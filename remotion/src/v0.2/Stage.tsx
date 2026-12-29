import React from "react";
import { rounded } from "./apps";
import { palm } from "./palm";
import { edit, HEIGHT, opening, press, progress, WIDTH } from "./timing";

type Shot = { frame: number };

export const Opening: React.FC<Shot> = ({ frame }) => (
  <>
    <rect
      id="curtain"
      width={WIDTH}
      height={HEIGHT}
      fill="#fffef9"
      opacity={1 - progress(frame, opening.reveal)}
    />
    {frame < opening.fadeText[1] && (
      <text
        x={WIDTH / 2}
        y={HEIGHT / 2 + 21}
        textAnchor="middle"
        fontFamily={rounded}
        fontSize={78}
        fontWeight={600}
        fill="#14151a"
        opacity={1 - progress(frame, opening.fadeText)}
      >
        {opening.text}
      </text>
    )}
  </>
);

const marks = {
  control: "M-25 11L0 -14L25 11",
  option: "M-31 -21H-16L13 21H30M6 -21H30",
  tab: "M-34 0H20M1 -20L21 0L1 20M33 -25V25",
};

const Key = ({ x, name, down }: { x: number; name: keyof typeof marks; down: number }) => (
  <g transform={`translate(${x} 0)`}>
    <rect
      x="-72"
      y="-53"
      width="144"
      height="144"
      rx="31"
      fill="#103653"
      opacity=".15"
      filter="url(#lift)"
    />
    <rect x="-72" y="-63" width="144" height="144" rx="31" fill="#0e5263" />
    <g transform={`translate(0 ${down * 9})`}>
      <rect x="-72" y="-72" width="144" height="144" rx="31" fill="#fffbee" />
      <rect x="-72" y="-72" width="144" height="144" rx="31" fill="#ffd579" opacity={down} />
      <path
        d={marks[name]}
        fill="none"
        stroke="#123a4b"
        strokeWidth="10"
        strokeLinecap="round"
        strokeLinejoin="round"
      />
    </g>
  </g>
);

export const Keys: React.FC<Shot> = ({ frame }) => {
  if (frame < edit.keysIn[0] || frame > edit.keysOut[1]) return null;
  const reveal = progress(frame, edit.keysIn) - progress(frame, edit.keysOut);
  const modifiers = press(frame, edit.keysIn[1], edit.keysOut[0]);
  return (
    <g transform={`translate(1399 ${540 + (1 - reveal) * 40})`} opacity={reveal}>
      <Key name="control" x={-166} down={modifiers} />
      <Key name="option" x={0} down={modifiers} />
      <Key name="tab" x={166} down={Math.max(...edit.tab.map((f) => press(frame, f)))} />
    </g>
  );
};

export const EndCard: React.FC<Shot> = ({ frame }) => {
  const name = progress(frame, edit.title);
  const subtitle = progress(frame, edit.signoff);
  return (
    <g textAnchor="middle" fontFamily={rounded} fill="#fffef6">
      <g transform={`translate(0 ${(1 - name) * 58})`} opacity={name}>
        <path d={palm} transform="translate(508 283) scale(.69)" />
        <text x="1084" y="473" fontSize="200" fontWeight="700" letterSpacing="-8">
          Islands
        </text>
      </g>
      <text x="960" y={589 + (1 - subtitle) * 24} fontSize="60" fontWeight="600" opacity={subtitle}>
        0.2.0 · Free for macOS
      </text>
    </g>
  );
};
