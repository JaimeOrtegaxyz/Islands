import { Artwork } from "./Artwork";
import { W } from "./apps";
import { cable, cabinFrame, mix } from "./timing";

// A fixed sheet of paper. The hanger follows the original pencil line,
// in the 1672 × 941 coordinates of the drawing. Only the cabin travels.
function cabinAt(frame: number) {
  const { interval, brake, stop } = cable;
  const t = Math.min(stop, Math.floor(frame / interval) * interval);
  const deceleration = Math.max(0, t - brake) ** 2 / (2 * (stop - brake));
  const x = mix(880, 1124, (t - deceleration) / ((stop + brake) / 2));
  return { x, y: 571.8 + (x - 1070) * 0.135 };
}

// The landscape drawing leaves a narrow strip for the document swatches.
const inks = ["#20233e", "#0a3ce2", "#00886e", "#718038", "#ffda33", "#fc510c", "#b13346"];

const paper = { x: -61, y: -20, scale: 0.335, width: 1672, height: 941 };
const drawingBottom = paper.y + paper.scale * paper.height;

export const Sketchbook = ({ frame, bodyHeight }: { frame: number; bodyHeight: number }) => {
  const { x, y } = cabinAt(cabinFrame(frame));
  const swatchY = (drawingBottom + bodyHeight) / 2;
  return (
    <>
      <g transform={`translate(${paper.x} ${paper.y}) scale(${paper.scale})`}>
        <Artwork name="coast" width={paper.width} height={paper.height} />
        <g transform={`translate(${x} ${y})`}>
          <Artwork name="cabin" x={-71} y={-18} width={142} height={142} />
        </g>
      </g>
      <g transform={`translate(${W / 2} ${swatchY})`}>
        {inks.map((ink, i) => (
          <g key={ink} transform={`translate(${(i - 3) * 40} 0)`}>
            {i === 5 && <circle r={15} stroke={ink} strokeWidth={1.7} fill="none" />}
            <circle r={11} fill={ink} stroke="white" strokeOpacity=".22" strokeWidth=".7" />
          </g>
        ))}
      </g>
    </>
  );
};
