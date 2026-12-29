import { Groove } from "./Groove";
import { apps, W } from "./apps";
import { meterPhase } from "./timing";

type PlayerProps = { frame: number; chrome: string; bodyHeight: number };
const coverHeight = 232;
const thumb = 5.6;
const pause = 26;

// Three cubic segments from notch to tip. Reverse the control points
// and reflect them to close the other side without a centre seam.
const half = [
  [0, -5.8],
  [1.4, -8.6],
  [3.35, -10],
  [5.8, -10],
  [9.05, -10],
  [11.35, -7.05],
  [11.35, -3.65],
  [11.35, 1.15],
  [7.25, 5.2],
  [0, 10],
];
const reflected = half
  .slice(0, -1)
  .reverse()
  .map(([x, y]) => [-x, y]);
const heart = `M${half[0]} C${[...half.slice(1), ...reflected].join(" ")} Z`;

const Skip = ({ side }: { side: 1 | -1 }) => (
  <path
    transform={`translate(${side * 70} 0) scale(${side} 1)`}
    d="M-13.5 -8.5L.5 0L-13.5 8.5Z M0 -8.5L13.5 0L0 8.5Z"
    stroke="currentColor"
    strokeWidth="1.1"
    strokeLinejoin="round"
  />
);

const Transport = ({ frame, chrome, bodyHeight }: PlayerProps) => {
  // Equal clear space above, between and below the two rows.
  const gap = (bodyHeight - coverHeight - 2 * (thumb + pause)) / 3;
  const trackY = coverHeight + gap + thumb;
  const rowY = bodyHeight - gap - pause;
  const position = 80 + frame / 15;
  return (
    <g fill="currentColor">
      <g transform={`translate(21 ${trackY})`}>
        <rect y="-2" width={W - 42} height="4" rx="2" opacity=".2" />
        <rect y="-2" width={position} height="4" rx="2" />
        <circle cx={position} r={thumb} />
      </g>
      <g transform={`translate(${W / 2} ${rowY})`}>
        <path transform="translate(-135 0)" d={heart} />
        <Skip side={-1} />
        <circle r={pause} />
        <path d="M-6 -8V8M6 -8V8" fill="none" stroke={chrome} strokeWidth="6" strokeLinecap="round" />
        <Skip side={1} />
        <g transform="translate(135 0)">
          {[-3, -2, -1, 0, 1, 2, 3].map((i) => {
            const distance = Math.abs(i);
            const h = [17, 9, 13, 7][distance] + 4 * Math.sin(meterPhase(frame) - distance * 1.3);
            return <rect key={i} x={i * 4 - 1.3} y={-h / 2} width="2.6" height={h} rx="1.3" />;
          })}
        </g>
      </g>
    </g>
  );
};

export const Turntable = (props: PlayerProps) => (
  <>
    <rect width={W} height={coverHeight} fill={apps.radio.color} />
    <g transform="translate(177 93) scale(.195) translate(-627 -600)">
      <Groove frame={props.frame} />
    </g>
    <Transport {...props} />
  </>
);
