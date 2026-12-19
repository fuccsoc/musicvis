import { useCallback, useEffect, useRef, useState } from "react";
import type { AppSettings } from "../../shared/types";

export function useSettings(): [AppSettings | null, (patch: Partial<AppSettings>) => Promise<void>] {
  const [settings, setSettings] = useState<AppSettings | null>(null);
  const requestIdRef = useRef(0);

  useEffect(() => {
    void window.visualizerApi.getSettings().then((loaded) => {
      if (requestIdRef.current === 0) {
        setSettings(loaded);
      }
    });
  }, []);

  const update = useCallback(async (patch: Partial<AppSettings>): Promise<void> => {
    const requestId = ++requestIdRef.current;
    // Apply locally first so sliders stay responsive during the IPC round trip.
    setSettings((previous) => (previous ? { ...previous, ...patch } : previous));
    const persisted = await window.visualizerApi.updateSettings(patch);
    if (requestId === requestIdRef.current) {
      setSettings(persisted);
    }
  }, []);

  return [settings, update];
}
