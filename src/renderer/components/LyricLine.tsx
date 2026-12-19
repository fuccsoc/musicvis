import { useEffect, useState } from "react";
import { lyricMatchAt } from "../../shared/lyrics";
import type { TrackInfo } from "../../shared/types";

interface Props {
  track: TrackInfo | null;
}

export function LyricLine({ track }: Props) {
  const [now, setNow] = useState(() => Date.now());
  const ticking = Boolean(track && track.playbackState === "playing" && track.lyricLines.length);

  useEffect(() => {
    if (!ticking) {
      return;
    }
    setNow(Date.now());
    const intervalId = window.setInterval(() => setNow(Date.now()), 80);
    return () => window.clearInterval(intervalId);
  }, [ticking]);

  let match = { index: -1, text: "" };
  if (track) {
    const elapsed = track.playbackState === "playing" ? Math.max(0, now - track.positionUpdatedAt) / 1000 : 0;
    const rawPosition = track.position + elapsed;
    const position = track.duration > 0 ? Math.min(track.duration, rawPosition) : rawPosition;
    match = lyricMatchAt(track.lyricLines, position);
  }

  const lineKey = match.text ? `${track?.id ?? "none"}:${match.index}` : "empty";

  return (
    <p className="lyric-line">
      <span key={lineKey} className="lyric-line-text">
        {match.text}
      </span>
    </p>
  );
}
