import type { CSSProperties } from "react";

/**
 * A burst of magic sparks from the middle of its parent, once. Remount it (a new `key`) to burst
 * again. Purely decorative; hidden for people who prefer reduced motion.
 */
export function Sparks({
  count = 18,
  reach = 72,
  tone = "magic",
}: {
  count?: number;
  /** How far the sparks fly, in px. */
  reach?: number;
  /** "magic": purple and gold, for a Wizard; "gold": for taking a trick. */
  tone?: "magic" | "gold";
}) {
  return (
    <span className={`sparks sparks-${tone}`} aria-hidden="true">
      {Array.from({ length: count }, (_, index) => {
        // Spread evenly around the circle, with a fixed wobble so it doesn't look regular.
        const wobble = ((index * 37) % 11) / 11;
        const angle = (index / count) * 2 * Math.PI + wobble * 0.5;
        const distance = reach * (0.6 + 0.4 * (((index * 53) % 7) / 7));
        const style = {
          "--dx": `${Math.cos(angle) * distance}px`,
          "--dy": `${Math.sin(angle) * distance}px`,
          "--delay": `${(index % 4) * 40}ms`,
          "--size": `${4 + ((index * 29) % 5)}px`,
        } as CSSProperties;
        return (
          <span
            // biome-ignore lint/suspicious/noArrayIndexKey: a fixed number of identical sparks
            key={index}
            className={index % 3 === 0 ? "spark spark-star" : "spark"}
            style={style}
          />
        );
      })}
    </span>
  );
}
