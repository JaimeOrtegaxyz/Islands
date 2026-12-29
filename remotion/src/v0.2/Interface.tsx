import React from "react";
import { interpolateColors } from "remotion";

import { App, apps, H, original, reordered, rounded, slimBand, system, toolbar, W } from "./apps";
import { Shell, mint } from "./Shell";
import { Sketchbook } from "./Sketchbook";
import { Turntable } from "./Turntable";
import { edit, mix, pillFrames, press, progress, slide, switcherOpacity } from "./timing";

export const Material = () => (
  <defs>
    <filter id="lift" x="-30%" y="-30%" width="160%" height="170%" colorInterpolationFilters="sRGB">
      <feGaussianBlur stdDeviation="10" />
    </filter>
    <filter id="contact" x="-25%" y="-40%" width="150%" height="200%">
      <feGaussianBlur stdDeviation="2.5" />
    </filter>
    <filter id="tiny" x="-20%" y="-120%" width="140%" height="340%">
      <feGaussianBlur stdDeviation="1" />
    </filter>
  </defs>
);

export const Icon: React.FC<{ app: App; x: number; y: number; size: number }> = ({
  app,
  x,
  y,
  size,
}) => (
  <g transform={`translate(${x} ${y}) scale(${size / 48})`}>
    <rect
      x="-20"
      y="-18"
      width="40"
      height="40"
      rx="10"
      fill="#151638"
      opacity=".22"
      filter="url(#tiny)"
    />
    <rect
      x="-20"
      y="-20"
      width="40"
      height="40"
      rx="10"
      fill={apps[app].color}
      stroke="white"
      strokeWidth=".6"
      strokeOpacity=".42"
    />
    {app === "sketchbook" ? (
      <>
        <path
          d="M-12 12L0 10L-3 14L11 12"
          stroke="#fff6d6"
          strokeWidth="2.3"
          strokeLinecap="round"
          strokeLinejoin="round"
          fill="none"
        />
        <g transform="rotate(42)">
          <path d="M-5 -15Q-5 -17 -3 -17H3Q5 -17 5 -15V7L1 15Q0 16 -1 15L-5 7Z" fill="#172453" />
          <path d="M-5 -11H5V6H-5Z" fill="#fff6d6" />
          <path d="M-5 -7H5M-5 3H5" stroke="#172453" strokeWidth="1.8" />
        </g>
      </>
    ) : app === "shell" ? (
      <path
        d="M-12 -8L-4 0L-12 8M1.5 8H12"
        fill="none"
        stroke={mint}
        strokeWidth="5"
        strokeLinecap="round"
        strokeLinejoin="round"
      />
    ) : (
      <>
        <circle r="15" fill="#11110e" />
        <circle r="5.4" fill="#fff7d6" />
        <circle r="1.8" fill="#11110e" />
        <path
          d="M-11 0A11 11 0 0 1 -5 -10M11 0A11 11 0 0 1 5 10"
          fill="none"
          stroke="#fff7d6"
          strokeWidth="2"
          strokeLinecap="round"
        />
      </>
    )}
  </g>
);

const Tools: React.FC<{ app: App }> = ({ app }) => (
  <g
    stroke="currentColor"
    strokeWidth="1.45"
    strokeLinecap="round"
    strokeLinejoin="round"
    fill="none"
    opacity=".8"
  >
    <g transform="translate(-22 0)">
      {app === "sketchbook" && (
        <>
          <path d="M-2.4 -1.4H-4.1Q-5.2 -1.4 -5.2 -.3V5Q-5.2 6.1 -4.1 6.1H4.1Q5.2 6.1 5.2 5V-.3Q5.2 -1.4 4.1 -1.4H2.4" />
          <path d="M0 1.8V-6.1M-2.8 -3.3L0 -6.1L2.8 -3.3" />
        </>
      )}
      {app === "shell" && (
        <>
          <circle cx="-1.2" cy="-1.2" r="4.7" />
          <path d="M2.12 2.12L5.9 5.9" />
        </>
      )}
      {app === "radio" && <path d="M-6 -4H6M-6 0H6M-6 4H6" />}
    </g>
    <circle r="6.1" />
    <g fill="currentColor" stroke="none">
      {[-2.85, 0, 2.85].map((x) => (
        <circle key={x} cx={x} r=".88" />
      ))}
    </g>
  </g>
);

type WindowProps = {
  app: App;
  frame: number;
  x: number;
  band: number;
  visible: boolean;
  night: number;
};

// The slot stays 360 × 400. Reserving the marker band moves the window's
// top edge while its bottom stays put. Content starts at the toolbar.
const dayChrome = { shell: "#1c1f24", sketchbook: "#fff5e8", radio: "#f6f6e9" };

export const AppWindow = ({ app, frame, x, band, visible, night }: WindowProps) => {
  const height = H - band;
  const bodyHeight = height - toolbar;
  const ink = app === "shell" ? "#f4f4f6" : interpolateColors(night, [0, 1], ["#242437", "#f4f4f6"]);
  const chrome = interpolateColors(night, [0, 1], [dayChrome[app], "#282837"]);
  return (
    <g id={app} transform={`translate(${x} ${band})`} display={visible ? undefined : "none"}>
      <defs>
        <clipPath id={`window-${app}`}>
          <rect width={W} height={height} rx="14" />
        </clipPath>
        <clipPath id={`body-${app}`}>
          <rect y={toolbar} width={W} height={H} />
        </clipPath>
      </defs>
      <g fill="#072b40">
        <rect y="11" width={W} height={height} opacity=".26" rx="15" filter="url(#lift)" />
        <rect y="2" width={W} height={height} opacity=".19" rx="14" filter="url(#contact)" />
      </g>
      <g clipPath={`url(#window-${app})`}>
        <rect width={W} height={height} fill={chrome} />
        <g clipPath={`url(#body-${app})`}>
          <g transform={`translate(0 ${toolbar})`} color={ink}>
            {app === "sketchbook" ? (
              <Sketchbook frame={frame} bodyHeight={bodyHeight} />
            ) : app === "shell" ? (
              <Shell frame={frame} />
            ) : (
              <Turntable frame={frame} chrome={chrome} bodyHeight={bodyHeight} />
            )}
          </g>
        </g>
        <g transform={`translate(0 ${toolbar / 2})`} color={ink}>
          {["#ff5f57", "#ffbd2e", "#28c840"].map((color, i) => (
            <circle
              key={color}
              cx={17 + 16 * i}
              r="5"
              fill={color}
              stroke="#141026"
              strokeOpacity=".12"
              strokeWidth=".5"
            />
          ))}
          <text
            x={W / 2}
            y="3.9"
            fontFamily={system}
            fontWeight="600"
            fontSize="11.5"
            textAnchor="middle"
            fill={ink}
          >
            {apps[app].title}
          </text>
          <g transform={`translate(${W - 19} 0)`}>
            <Tools app={app} />
          </g>
        </g>
        <path d={`M0 ${toolbar}H${W}`} stroke="#272036" strokeOpacity=".15" strokeWidth=".65" />
      </g>
      <rect
        x=".25"
        y=".25"
        width={W - 0.5}
        height={height - 0.5}
        rx="13.75"
        stroke="white"
        strokeOpacity=".42"
        fill="none"
        strokeWidth=".5"
      />
    </g>
  );
};

// Keep layout and hit testing in the same window coordinates.
const tabWidth = (count: number) => (W - 2 * (4 + 1)) / count;
const cell = tabWidth(3);
const center = (index: number) => 5 + (index + 0.5) * cell;
const tip = (index: number) => center(index) + 42;

const pointer = (frame: number) => {
  const enter = progress(frame, edit.cursorIn);
  const left = progress(frame, edit.pointAtSketchbook);
  const drag = progress(frame, edit.drag);
  // The pointer stays at the drop location through its entire fade.
  const x = mix(520, tip(1), enter) - cell * left + 2 * cell * drag;
  const y = 11 + 290 * (1 - enter) + 22 * Math.sin(Math.PI * left) - 2 * Math.sin(Math.PI * drag);
  const index = Math.floor((x - 5) / cell);
  const inside = frame <= edit.drop && y >= 1 && y <= 19 && index >= 0 && index < 3;
  const dragging = frame >= edit.drag[0] && frame < edit.drop && drag * 2 * cell > 4;
  const held = press(frame, edit.grab, edit.drop);
  const down = Math.max(
    held,
    press(frame, edit.clickShell - edit.clickHold),
    press(frame, edit.clickSketchbook - edit.clickHold),
  );
  return { x, y, index, inside, dragging, down };
};

export const Cursor: React.FC<{ frame: number }> = ({ frame }) => {
  if (frame < edit.cursorIn[0] || frame > edit.cursorOut[1]) return null;
  const { x, y, down } = pointer(frame);
  const shape = "M0 0L.4 18L5 13.5L8.6 21.4L12.3 19.7L8.6 12L15.3 11.5Z";
  return (
    <g
      id="pointer"
      transform={`translate(${x} ${y}) scale(${1 - 0.17 * down})`}
      opacity={1 - progress(frame, edit.cursorOut)}
      strokeLinejoin="round"
    >
      <path d={shape} transform="translate(0 1.3)" opacity=".38" filter="url(#tiny)" />
      <path d={shape} stroke="white" strokeWidth="1.3" fill="#161324" />
    </g>
  );
};

const changes = [
  { at: edit.shellIn[1], index: 1, count: 2 },
  { at: edit.radioIn[1], index: 2, count: 3 },
  { at: edit.clickShell, index: 1, count: 3 },
  { at: edit.clickSketchbook, index: 0, count: 3 },
  { at: edit.drop, index: 2, count: 3 },
  // The style change keeps the selection. All shortcut presses share one cycle.
  ...[...edit.tab, ...edit.slimTab].map((at, press) => ({
    at,
    index: press % reordered.length,
    count: reordered.length,
  })),
];

export const stackAt = (frame: number) => {
  const events = changes.filter((c) => c.at <= frame);
  if (!events.length) return { order: original.slice(0, 1), index: 0, offset: 0 };
  const next = events[events.length - 1];
  const last = events[events.length - 2] ?? next;
  const order = frame >= edit.drop ? reordered : original.slice(0, next.count);
  const offset = mix(
    last.index * tabWidth(last.count),
    next.index * tabWidth(next.count),
    progress(frame, [next.at, next.at + pillFrames], slide),
  );
  return { order, index: next.index, offset };
};

type MarkerProps = { frame: number; stack: ReturnType<typeof stackAt> };

const textWidths = { sketchbook: 57, shell: 25, radio: 40 };

// Keep the selected pill visible as it narrows into its own coloured dash.
export const Markers = ({ frame, stack, slim }: MarkerProps & { slim: number }) => {
  const { order, index, offset } = stack;
  const width = tabWidth(order.length);
  const mouse = pointer(frame);
  const labelOpacity = Math.max(0, 1 - 9 * slim);
  const w = mix(width, 28, slim);
  const h = mix(16, 4, slim);
  const y = mix(2, 3, slim);
  return (
    <>
      {slim < 1 && (
        <g opacity={1 - slim}>
          <rect
            x={mix(4, 11, slim)}
            y={y - 1}
            width={mix(W - 8, 94, slim)}
            height={h + 2}
            rx={h / 2 + 1}
            fill="#c1d0d2"
            stroke="black"
            strokeOpacity=".12"
            strokeWidth=".5"
          />
        </g>
      )}
      {order.map((app, i) => {
        const selected = i === index;
        if (!selected && !slim) return null;
        const x = mix(5 + (selected ? offset : i * width), 12 + i * 32, slim);
        const color = selected ? interpolateColors(slim, [0, 1], ["#ffffff", apps[app].tint]) : "white";
        return (
          <g key={app} transform={`translate(${x} ${y})`} opacity={selected ? 1 : slim}>
            <rect
              y={mix(0.5, 1, slim)}
              width={w}
              height={h}
              rx={h / 2}
              opacity={mix(0.24, 0.4, slim)}
              filter="url(#tiny)"
            />
            <rect width={w} height={h} rx={h / 2} fill={color} fillOpacity={selected ? 1 : 0.3} />
            <rect
              x=".25"
              y=".25"
              width={w - 0.5}
              height={h - 0.5}
              rx={h / 2 - 0.25}
              stroke="black"
              strokeOpacity={slim * 0.4}
              strokeWidth=".5"
              fill="none"
            />
          </g>
        );
      })}
      {labelOpacity > 0 && (
        <g opacity={labelOpacity}>
          {mouse.inside && !mouse.dragging && mouse.index !== index && (
            <rect x={5 + mouse.index * width} y="2" width={width} height="16" rx="8" opacity=".06" />
          )}
          {order.map((app, i) => {
            const x = 5 + (i + 0.5) * width - (textWidths[app] + 19) / 2;
            return (
              <g key={app} opacity={mouse.dragging && i === 0 ? 0.4 : 1}>
                <Icon app={app} size={14} x={x + 7} y={10} />
                <text
                  x={x + 19}
                  y="13.45"
                  fontFamily={system}
                  fontSize="10"
                  fontWeight={i === index ? 600 : 500}
                  fill={i === index ? "#14151a" : "#292930"}
                >
                  {apps[app].title}
                </text>
              </g>
            );
          })}
          {mouse.dragging && mouse.index > 0 && (
            <rect
              x={5 + (mouse.index + 1) * width - 2}
              y="4"
              width="2"
              height="12"
              rx="1"
              fill="#146f80"
            />
          )}
        </g>
      )}
    </>
  );
};

export const Switcher = ({ frame, stack }: MarkerProps) => {
  const alpha = switcherOpacity(frame);
  if (alpha === 0) return null;
  const { order, index } = stack;
  const selected = apps[order[index]];
  // 12 pt insets, 3 x 56 pt cells, 4 pt gaps. The 200 x 118 pt popover
  // is centred on the window, excluding the 10 pt marker band.
  return (
    <g id="switcher" transform={`translate(${W / 2 - 100} ${(H + slimBand) / 2 - 59})`} opacity={alpha}>
      <rect y="6" width="200" height="118" rx="20" opacity=".34" filter="url(#lift)" />
      <rect width="200" height="118" rx="20" fill="#515159" fillOpacity=".983" />
      <rect
        x=".25"
        y=".25"
        width="199.5"
        height="117.5"
        rx="19.75"
        stroke="white"
        strokeOpacity=".15"
        strokeWidth=".5"
        fill="none"
      />
      <rect x={12 + index * 60} y="12" width="56" height="56" rx="13" fill="white" opacity=".16" />
      {order.map((app, i) => (
        <Icon key={app} app={app} size={42} x={40 + i * 60} y={40} />
      ))}
      <g fill="white" textAnchor="middle">
        <text x="100" y="88" fontFamily={system} fontWeight="600" fontSize="12">
          {selected.title}
        </text>
        <text x="100" y="104.5" fontFamily={rounded} fontWeight="600" opacity=".61" fontSize="11">
          {`${selected.app} · ${index + 1} of 3`}
        </text>
      </g>
    </g>
  );
};
