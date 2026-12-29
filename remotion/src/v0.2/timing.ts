import { Easing } from "remotion";

export const FPS = 60;
export const WIDTH = 1920;
export const HEIGHT = 1080;

type Range = readonly [number, number];

// Both in-points are frames of the original 45 s recording. The desktop
// keeps its own frame zero, just before the downbeat at 18.158 s.
const desktopIn = 1088;
const duration = 45 * FPS - desktopIn;
export const music = {
  file: "background_song.wav",
  trimBefore: 922,
  gain: 0.61,
  fadeIn: 84,
  fadeOut: 19,
} as const;

export const opening = {
  text: "Some windows just belong together.",
  frames: desktopIn - music.trimBefore,
  fadeText: [-22, -4],
  reveal: [-6, 8],
} as const;

export const edit = {
  end: duration,
  shellIn: [32, 44],
  radioIn: [94, 106],
  pushToTabs: [112, 186],

  clickHold: 6,
  cursorIn: [188, 222],
  clickShell: 232,
  pointAtSketchbook: [260, 302],
  clickSketchbook: 316,
  grab: 378,
  drag: [386, 468],
  drop: 482,
  cursorOut: [486, 522],

  pullToKeys: [522, 582],
  keysIn: [552, 582],
  tab: [630, 692, 754, 818],
  keysOut: [842, 862],

  moonlight: [838, 928],
  compare: [848, 928],
  labelsIn: [910, 934],
  changeStyle: [994, 1018],
  labelsOut: [1086, 1108],
  lowerCamera: [1096, 1144],
  slimTab: [1194, 1258],
  release: 1318,

  // Anchor the final shot to the same notes regardless of the entrance.
  intoArt: [duration - 240, duration - 156],
  title: [duration - 162, duration - 130],
  signoff: [duration - 142, duration - 116],
} as const;

export const releaseFrames = opening.frames + edit.end;

const ease = Easing.bezier(0.42, 0, 0.58, 1);
export const slide = Easing.bezier(0.2, 0.8, 0.2, 1);
export const snap = Easing.bezier(0.3, 0.06, 0.16, 1);
export const linear = (t: number) => t;
export const mix = (from: number, to: number, t: number) => from + (to - from) * t;
export const progress = (frame: number, [start, end]: Range, curve = ease) =>
  curve(Math.min(1, Math.max(0, (frame - start) / (end - start))));

// One continuous track. The two-beat rise flattens out before the reveal.
export const musicVolume = (frame: number) => {
  const rise = Math.sin((Math.PI / 2) * progress(frame, [0, music.fadeIn], linear));
  const tail = progress(frame, [releaseFrames - music.fadeOut, releaseFrames], linear);
  return music.gain * rise * (1 - tail);
};

// AppKit timings from StackMarkers.swift. One held chord cycles all three apps.
export const pillFrames = 0.2 * FPS;
export const switcherOpacity = (frame: number) => {
  const start = edit.slimTab[0];
  const out = Math.max(edit.release, edit.slimTab[1] + 0.6 * FPS);
  return progress(frame, [start, start + 0.08 * FPS]) * (1 - progress(frame, [out, out + 0.28 * FPS]));
};

export const press = (frame: number, down: number, up = down + 7) =>
  progress(frame, [down - 4, down]) * (1 - progress(frame, [up, up + 7]));

// Use the track's own timebase to keep the two-beat groove in phase.
const beat = (60 * FPS) / 86;
const downbeat = 1592 - desktopIn; // 26.53 s on the master
const beatPosition = (frame: number) => (frame - downbeat) / beat;
export const meterPhase = (frame: number) => beatPosition(frame) * Math.PI * 2;

export const drawingAt = (frame: number) => {
  const pulse = Math.floor(beatPosition(frame));
  // Each weight change gets five or six frames, then nine drawings on fours.
  const next = downbeat + Math.ceil((pulse + 1) * beat);
  const passing = Math.floor((frame - next) / 4) + 10;
  return Math.abs(pulse % 2) * 10 + Math.max(0, passing);
};

// Keep the original drawing exposures on the final musical phrase.
// Stretch only the part of the trip where Sketchbook is behind other apps.
export const cable = { interval: 18, brake: 1146, stop: 1304 } as const;
export const cabinFrame = (frame: number) =>
  frame - (edit.signoff[1] - cable.stop) * progress(frame, [edit.tab[3], edit.slimTab[1]], linear);

// The snap peaks at 20 ms. The flip lands 270 ms into its file.
export const effectFrames = 36;
const click = (at: number, gain = 0.29) => ({ file: "snap.mp3", from: at - 1, gain });
const lift = (at: number, gain: number) => ({ file: "spawn.mp3", from: at, gain });
const flip = (at: number) => ({ file: "flip.mp3", from: at - 16, gain: 0.24 });

export const sounds = [
  click(edit.shellIn[1], 0.42),
  click(edit.radioIn[1], 0.42),
  click(edit.clickShell),
  click(edit.clickSketchbook),
  click(edit.grab, 0.16),
  flip(edit.drop),
  ...edit.tab.map(flip),
  lift((edit.changeStyle[0] + edit.changeStyle[1]) / 2, 0.25),
  lift(edit.slimTab[0], 0.28),
  flip(edit.slimTab[1]),
  lift(edit.title[1], 0.22),
];
