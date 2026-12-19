import fs from "node:fs";
import path from "node:path";
import { app } from "electron";
import type { AppSettings } from "../shared/types";
import { log } from "./logger";

export const defaultSettings: AppSettings = {
  fullscreen: false,
  alwaysOnTop: false,
  clickThrough: false,
  showAlbum: false,
  showNothingPlaying: true,
  artworkBlur: 12,
  artworkBrightness: 0.7,
  overlayOpacity: 0.85,
  waveformWidthPercent: 100,
  waveformHeight: 200,
  lineWidth: 1,
  waveformColorStart: "#7dd3fc",
  waveformColorEnd: "#f0abfc",
  waveformFillOpacity: 0.8,
  waveformGlow: 44,
  spectrumBucketCount: 384,
  bassLevel: 0.6,
  autoScaleStrength: 1,
  autoScaleMaxGain: 2.2,
  sensitivity: 4,
  smoothing: 0.75,
  idleAmplitude: 0,
  textScale: 1
};

let current: AppSettings | null = null;

/** Keeps only known keys whose value type matches the default. */
export function sanitizeSettingsPatch(input: unknown): Partial<AppSettings> {
  if (!input || typeof input !== "object" || Array.isArray(input)) {
    return {};
  }
  const patch: Record<string, unknown> = {};
  for (const [key, value] of Object.entries(input)) {
    if (!Object.prototype.hasOwnProperty.call(defaultSettings, key)) {
      continue;
    }
    const expected = typeof defaultSettings[key as keyof AppSettings];
    if (typeof value === expected && (expected !== "number" || Number.isFinite(value))) {
      patch[key] = value;
    }
  }
  return patch as Partial<AppSettings>;
}

export function parseSettingsJSON(raw: string): AppSettings {
  return {
    ...defaultSettings,
    ...sanitizeSettingsPatch(JSON.parse(raw))
  };
}

function settingsPath(): string {
  return path.join(app.getPath("userData"), "settings.json");
}

export function getSettings(): AppSettings {
  if (!current) {
    try {
      current = parseSettingsJSON(fs.readFileSync(settingsPath(), "utf8"));
    } catch {
      current = { ...defaultSettings };
    }
  }
  return current;
}

export function updateSettings(patch: Partial<AppSettings>): AppSettings {
  current = { ...getSettings(), ...sanitizeSettingsPatch(patch) };
  try {
    fs.mkdirSync(path.dirname(settingsPath()), { recursive: true });
    fs.writeFileSync(settingsPath(), JSON.stringify(current, null, 2));
  } catch (error) {
    log("warn", `Settings save failed: ${String(error)}`);
  }
  return current;
}
