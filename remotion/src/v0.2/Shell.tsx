import React from "react";
import { apps, H, W } from "./apps";
import { FPS } from "./timing";

const readings = [
  ["06:00", 0.6],
  ["09:00", 1.4],
  ["12:00", 2.0],
  ["15:00", 1.2],
] as const;

const white = "#f4f3ee";
const quiet = "#a4a9b2";
export const mint = "#6ce6c6";
const lilac = "#c0b2ff";
const fontSize = 14.75;
const advance = fontSize * 0.60205; // Menlo
const leading = 16;
const cat = 2 * leading + 5;
const chart = cat + (readings.length + 2) * leading + 5;
const prompt = chart + (readings.length + 2) * leading;

const Prompt = ({ y, children }: { y: number; children?: React.ReactNode }) => (
  <text y={y} fill={white}>
    <tspan fill={lilac} fontWeight="bold">
      {apps.shell.title}
    </tspan>
    <tspan fill={quiet}>{" % "}</tspan>
    {children}
  </text>
);

export const Shell = ({ frame }: { frame: number }) => {
  const pulse = 0.65 + 0.35 * Math.cos((frame / FPS) * 2 * Math.PI);
  return (
    <g
      fontFamily={'Menlo, "SFMono-Regular", monospace'}
      fontSize={fontSize}
      fill={white}
      xmlSpace="preserve"
    >
      <rect width={W} height={H} fill={apps.shell.color} />
      <g transform="translate(19 18)">
        <Prompt y={0}>ls -m</Prompt>
        <text y={leading} fill={quiet}>
          chart.py, cove.csv, notes.md
        </text>
        <Prompt y={cat}>cat cove.csv</Prompt>
        <text y={cat + leading} fill={quiet}>
          time,height_m
        </text>
        {readings.map(([time, metres], i) => (
          <text key={time} y={cat + (i + 2) * leading} fill={quiet}>
            {time},{metres.toFixed(1)}
          </text>
        ))}
        <Prompt y={chart}>python3 chart.py cove.csv</Prompt>
        {readings.map(([time, metres], i) => (
          <text key={time} y={chart + (i + 1) * leading} fill={quiet}>
            {time}
            <tspan x={7 * advance} fill={mint}>
              {"█".repeat(Math.round(metres * 5))}
            </tspan>
            <tspan x={19 * advance} fill={white}>
              {metres.toFixed(1)} m
            </tspan>
          </text>
        ))}
        <Prompt y={prompt} />
        <rect
          x={8 * advance}
          y={prompt - 13.5}
          width={advance}
          height={leading}
          fill={white}
          opacity={pulse}
        />
      </g>
    </g>
  );
};
