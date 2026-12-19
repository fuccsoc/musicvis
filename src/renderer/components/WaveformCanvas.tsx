import { useEffect, useRef } from "react";
import { autoScaleSpectrumBuckets, calculateSpectrumBuckets, smoothWaveform } from "../lib/waveformMath";
import type { AppSettings } from "../../shared/types";

interface Props {
  getSamples: () => number[];
  settings: AppSettings;
}

export function WaveformCanvas({ getSamples, settings }: Props) {
  const canvasRef = useRef<HTMLCanvasElement | null>(null);
  const smoothedRef = useRef<number[]>([]);
  const autoScaleRef = useRef({ peak: 0, bassPeak: 0, bodyPeak: 0 });
  // Read settings through a ref so slider changes don't restart the render loop.
  const settingsRef = useRef(settings);
  settingsRef.current = settings;

  useEffect(() => {
    const canvas = canvasRef.current;
    if (!canvas) {
      return;
    }
    const context = canvas.getContext("2d");
    if (!context) {
      return;
    }

    let rafId = 0;

    const render = (): void => {
      const settings = settingsRef.current;
      const dpr = window.devicePixelRatio || 1;
      const width = canvas.clientWidth;
      const height = canvas.clientHeight;
      if (width <= 0 || height <= 0) {
        rafId = requestAnimationFrame(render);
        return;
      }
      const nextCanvasWidth = Math.floor(width * dpr);
      const nextCanvasHeight = Math.floor(height * dpr);
      if (canvas.width !== nextCanvasWidth || canvas.height !== nextCanvasHeight) {
        canvas.width = nextCanvasWidth;
        canvas.height = nextCanvasHeight;
      }
      context.setTransform(dpr, 0, 0, dpr, 0, 0);
      context.clearRect(0, 0, width, height);

      const sourceSamples = getSamples();
      const normalized = sourceSamples.map((sample) =>
        Math.max(-1, Math.min(1, sample * settings.sensitivity))
      );
      const bucketCount = Math.max(12, Math.min(384, Math.floor(settings.spectrumBucketCount)));
      const buckets = calculateSpectrumBuckets(normalized, bucketCount, settings.bassLevel);
      const scaled = autoScaleSpectrumBuckets(buckets, autoScaleRef.current, {
        strength: settings.autoScaleStrength,
        maxGain: settings.autoScaleMaxGain
      });
      autoScaleRef.current = scaled.state;
      const idle = new Array(buckets.length || bucketCount).fill(settings.idleAmplitude);
      const target = scaled.values.length ? scaled.values : idle;
      smoothedRef.current = smoothWaveform(smoothedRef.current, target, settings.smoothing);

      const bleed = settings.waveformGlow + settings.lineWidth + 8;
      const drawWidth = Math.max(0, width - bleed * 2);
      const drawHeight = Math.max(0, height - bleed * 2);
      const centerY = height / 2;
      const amplitude = Math.min(settings.waveformHeight, drawHeight / 2);

      const strokeGradient = context.createLinearGradient(bleed, 0, bleed + drawWidth, 0);
      strokeGradient.addColorStop(0, settings.waveformColorStart);
      strokeGradient.addColorStop(1, settings.waveformColorEnd);
      const fillGradient = context.createLinearGradient(0, centerY - amplitude, 0, centerY + amplitude);
      fillGradient.addColorStop(0, settings.waveformColorStart);
      fillGradient.addColorStop(0.5, settings.waveformColorEnd);
      fillGradient.addColorStop(1, settings.waveformColorStart);

      context.strokeStyle = strokeGradient;
      context.lineWidth = settings.lineWidth;
      context.lineJoin = "round";
      context.lineCap = "round";
      context.shadowColor = settings.waveformColorEnd;
      context.shadowBlur = settings.waveformGlow;

      const segmentWidth = drawWidth / Math.max(1, smoothedRef.current.length - 1);

      context.beginPath();
      smoothedRef.current.forEach((value, index) => {
        const x = bleed + index * segmentWidth;
        const y = centerY - value * amplitude;
        if (index === 0) {
          context.moveTo(x, y);
        } else {
          context.lineTo(x, y);
        }
      });
      for (let index = smoothedRef.current.length - 1; index >= 0; index -= 1) {
        const x = bleed + index * segmentWidth;
        const y = centerY + smoothedRef.current[index] * amplitude;
        context.lineTo(x, y);
      }
      context.closePath();
      context.globalAlpha = settings.waveformFillOpacity;
      context.fillStyle = fillGradient;
      context.fill();
      context.globalAlpha = 1;
      context.stroke();
      rafId = requestAnimationFrame(render);
    };

    rafId = requestAnimationFrame(render);
    return () => cancelAnimationFrame(rafId);
  }, [getSamples]);

  return <canvas ref={canvasRef} className="waveform-canvas" />;
}
