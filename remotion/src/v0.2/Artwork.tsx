import { Img, staticFile } from "remotion";
import { HEIGHT, WIDTH } from "./timing";

// The transparent ink pieces use the registration coordinates of the
// source drawing. Both shoes and all three background marks share a cel.
const ink = {
  fixed: [100, 138, 1064, 905],
  deck: [315, 295, 602, 445],
  blink: [395, 490, 224, 145],
  lid: [395, 490, 224, 145],
  swing: [149, 557, 210, 272],
  wave: [873, 392, 252, 252],
  curl: [873, 392, 252, 252],
  almost: [873, 392, 252, 252],
  fist: [873, 392, 252, 252],
  leftThigh: [375, 687, 145, 151],
  rightThigh: [701, 689, 150, 150],
  leftShin: [374, 780, 99, 121],
  rightShin: [750, 780, 99, 124],
} as const;

const art = {
  desktop: "desktop.jpg",
  night: "night.jpg",
  moonlight: "night-close.webp",
  coast: "coast.jpg",
  cabin: "cabin.png",
};

const url = (file: string) => staticFile(`v0.2/${file}`);
const drawing = (name: string) => `ink/${name}.png`;
const sources = [...Object.values(art), ...Object.keys(ink).map(drawing)];

export const PreloadArt = () => (
  <>
    {sources.map((file) => (
      <Img key={file} src={url(file)} style={{ display: "none" }} />
    ))}
  </>
);

type Bounds = { width: number; height: number; x?: number; y?: number };

export const Artwork = ({ name, ...bounds }: Bounds & { name: keyof typeof art }) => (
  <image xlinkHref={url(art[name])} preserveAspectRatio="xMidYMid slice" {...bounds} />
);

// Both paintings live in the original 1672 × 941 coordinate system.
// The close painting has soft outer edges and stays pinned as the camera moves.
const scale = WIDTH / 1672;
const top = (HEIGHT - 941 * scale) / 2;
export const Night = () => (
  <>
    <Artwork name="night" width={WIDTH} height={HEIGHT} />
    <Artwork
      name="moonlight"
      x={396 * scale}
      y={top + 94 * scale}
      width={902 * scale}
      height={566 * scale}
    />
  </>
);

export const Cel = ({ name }: { name: keyof typeof ink }) => {
  const [x, y, width, height] = ink[name];
  return <image xlinkHref={url(drawing(name))} x={x} y={y} width={width} height={height} />;
};
