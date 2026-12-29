import { Cel } from "./Artwork";
import { drawingAt } from "./timing";

// A two-beat exposure sheet. The body settles into each downbeat,
// the wrists finish a little later. The deck never changes scale.
// Columns: sway, dip, roll, left arm, right arm, fingers, eyelids.
type Drawing = readonly [
  number,
  number,
  number,
  number,
  number,
  "wave" | "curl" | "almost" | "fist",
  "open" | "lid" | "blink",
];
const drawings: readonly Drawing[] = [
  [-30, 26, -3, 8, 9, "wave", "open"],
  [-31, 24, -3.1, 8.5, 11, "wave", "open"],
  [-29, 18, -2.8, 7.5, 10, "wave", "open"],
  [-24, 10, -2.1, 5.5, 7, "wave", "open"],
  [-16, 3, -1.2, 3, 3, "wave", "open"],
  [-6, 0, -0.4, 0, -1, "wave", "open"],
  [5, 1, 0.4, -2, -5, "curl", "open"],
  [15, 6, 1.4, -4.5, -8, "almost", "open"],
  [23, 14, 2.1, -6.5, -10, "almost", "lid"],
  [28, 21, 2.7, -8, -10, "fist", "blink"],
  [31, 24, 3.1, -9, -8, "fist", "blink"],
  [31, 22, 3, -8.7, -7, "fist", "blink"],
  [28, 16, 2.6, -7.5, -7, "almost", "lid"],
  [23, 9, 2.1, -5.5, -6, "almost", "open"],
  [15, 3, 1.3, -3, -5, "curl", "open"],
  [5, 0, 0.4, 0, -4, "wave", "open"],
  [-5, 2, -0.6, 2, -3, "wave", "open"],
  [-15, 7, -1.4, 4, -1, "wave", "open"],
  [-23, 14, -2.2, 6, 2, "wave", "open"],
  [-28, 21, -2.7, 7, 6, "wave", "open"],
];

type Point = readonly [number, number];
const left = { hip: [477, 711], knee: [407, 810], ankle: [435, 881], side: 1 } as const;
const right = { hip: [746, 714], knee: [815, 812], ankle: [792, 881], side: -1 } as const;
const degree = Math.PI / 180;
const angle = (a: Point, b: Point) => Math.atan2(b[1] - a[1], b[0] - a[0]);
const length = (a: Point, b: Point) => Math.hypot(b[0] - a[0], b[1] - a[1]);

// Each piece pivots about its own registration point. Solve the knee at
// the intersection of the thigh and shin arcs, leaving the ankle fixed.
function legPose(leg: typeof left | typeof right, hip: Point) {
  const { ankle, knee, side } = leg;
  const a = length(leg.hip, knee);
  const b = length(ankle, knee);
  const d = length(hip, ankle);
  const turn = angle(hip, ankle) + side * Math.acos(Math.min(1, (d * d + a * a - b * b) / (2 * d * a)));
  const bend: Point = [hip[0] + a * Math.cos(turn), hip[1] + a * Math.sin(turn)];
  const thigh = (turn - angle(leg.hip, knee)) / degree;
  const shin = (angle(ankle, bend) - angle(ankle, knee)) / degree;
  return { hip, ankle, thigh, shin };
}

function poseAt(index: number) {
  const [x, y, roll, swing, lift, glove, eyes] = drawings[index];
  const cos = Math.cos(roll * degree),
    sin = Math.sin(roll * degree);
  const turn = ([px, py]: Point): Point => [
    614 + x + (px - 614) * cos - (py - 530) * sin,
    530 + y + (px - 614) * sin + (py - 530) * cos,
  ];
  return {
    x,
    y,
    roll,
    swing,
    lift,
    glove,
    eyes,
    leftLeg: legPose(left, turn(left.hip)),
    rightLeg: legPose(right, turn(right.hip)),
  };
}

const Leg = ({
  pose,
  model,
}: {
  pose: ReturnType<typeof legPose>;
  model: typeof left | typeof right;
}) => {
  const { hip, ankle, thigh, shin } = pose;
  return (
    <>
      <g transform={`rotate(${shin} ${ankle[0]} ${ankle[1]})`}>
        <Cel name={model === left ? "leftShin" : "rightShin"} />
      </g>
      <g
        transform={`translate(${hip[0]} ${hip[1]}) rotate(${thigh}) translate(${-model.hip[0]} ${-model.hip[1]})`}
      >
        <Cel name={model === left ? "leftThigh" : "rightThigh"} />
      </g>
    </>
  );
};

export const Groove = ({ frame }: { frame: number }) => {
  const { x, y, roll, swing, lift, glove, eyes, leftLeg, rightLeg } = poseAt(drawingAt(frame));
  return (
    <>
      <Leg model={left} pose={leftLeg} />
      <Leg model={right} pose={rightLeg} />
      <Cel name="fixed" />
      <g transform={`translate(${x} ${y}) rotate(${roll} 614 530)`}>
        <g transform={`rotate(${swing} 343 584)`}>
          <Cel name="swing" />
        </g>
        <g transform={`rotate(${lift} 893 603)`}>
          <Cel name={glove} />
        </g>
        <Cel name="deck" />
        {eyes !== "open" && <Cel name={eyes} />}
      </g>
    </>
  );
};
