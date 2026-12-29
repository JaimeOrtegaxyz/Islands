// Shell's dash is IconTint's weighted colour from a 32 × 32 rendering
// of the icon. Its colour share clears the 12% fallback threshold.
export const apps = {
  sketchbook: { title: "Sketchbook", app: "Crayon", color: "#ff7026", tint: "#ff7026" },
  shell: { title: "shoal", app: "Shell", color: "#090b0e", tint: "#64d5b7" },
  radio: { title: "Drift FM", app: "Stereo", color: "#24f808", tint: "#24f808" },
} as const;

export type App = keyof typeof apps;
export const original: App[] = ["sketchbook", "shell", "radio"];
export const reordered: App[] = ["shell", "radio", "sketchbook"];

// Virtual Mac points, before the camera transform.
export const W = 360;
export const H = 400;
export const toolbar = 31;
export const tabsBand = 20;
export const slimBand = 10;
export const system = '"SF Pro Text", -apple-system, "Helvetica Neue", sans-serif';
export const rounded = 'Quicksand, "SF Pro Rounded", sans-serif';
