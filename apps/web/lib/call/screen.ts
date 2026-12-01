import { ScreenSharePresets, type ScreenShareCaptureOptions, type TrackPublishOptions } from 'livekit-client';

/**
 * Screen sharing in full HD, as Google Meet does: captured at 1080p and sent sharp. Text and slides need
 * resolution more than motion, so the browser keeps the picture crisp and lowers the frame rate first when the
 * network or the computer is busy.
 */
export const screenCapture: ScreenShareCaptureOptions = {
  audio: true,
  resolution: { width: 1920, height: 1080, frameRate: 30 },
  contentHint: 'detail',
  selfBrowserSurface: 'exclude',
  surfaceSwitching: 'include',
  systemAudio: 'include',
};

export const screenPublish: TrackPublishOptions = {
  // Enough for sharp 1080p text, smoother when content moves (a video, scrolling).
  screenShareEncoding: { maxBitrate: 4_500_000, maxFramerate: 30, priority: 'high' },
  // A 720p middle layer, so people on a weak connection still get readable text instead of 360p.
  screenShareSimulcastLayers: [ScreenSharePresets.h720fps15],
  degradationPreference: 'maintain-resolution',
};
