// A video status is made small on this computer before it is locked and sent: about 720p, only the
// chosen part, and without where it was recorded.
import * as M from './mediabunny.js';
import { ApiError } from './core.js';

const bad = () => new ApiError(400, 'BAD_VIDEO', "This video can't be prepared on this computer. Post it from your phone.");

export async function small({ file, from, to, all, mute, w, h }, at) {
  const long = to - from, side = long <= 60 ? 1280 : 960, s = Math.min(1, side / Math.max(w, h)), even = (n) => Math.max(2, Math.round((n * s) / 2) * 2);
  const size = { width: even(w), height: even(h) }, bitrate = long <= 60 ? 2_500_000 : 1_500_000;
  // MP4 plays on every phone. A browser that can't make one makes a WebM, which Android plays too.
  const video = await M.getFirstEncodableVideoCodec(['avc', 'vp9', 'vp8'], { ...size, bitrate });
  if (!video) throw bad();
  const audio = mute ? null : await M.getFirstEncodableAudioCodec(video === 'avc' ? ['aac', 'opus'] : ['opus'], { numberOfChannels: 2, sampleRate: 48_000, bitrate: 128_000 });
  const mp4 = video === 'avc', target = new M.BufferTarget();
  let job;
  try {
    const input = new M.Input({ source: new M.BlobSource(file), formats: [M.MP4, M.QTFF, M.WEBM, M.MATROSKA] });
    const sound = await input.getPrimaryAudioTrack();
    job = await M.Conversion.init({
      input,
      output: new M.Output({ format: mp4 ? new M.Mp4OutputFormat({ fastStart: 'in-memory' }) : new M.WebMOutputFormat(), target }),
      video: (t, n) => (n > 1 ? { discard: true } : { ...size, fit: 'contain', codec: video, bitrate, frameRate: 30, forceTranscode: true }),
      audio: (t, n) => (!audio || n > 1 ? { discard: true } : { codec: audio, bitrate: 128_000, numberOfChannels: 2, sampleRate: 48_000, forceTranscode: true }),
      trim: { start: from, end: Math.min(to, all) },
      tags: {},
      showWarnings: false,
    });
    const kept = (t) => job.utilizedTracks.some((x) => x.type === t);
    if (!job.isValid || !kept('video') || (sound && audio && !kept('audio'))) throw bad();
    job.onProgress = at;
    await job.execute();
  } catch (e) {
    console.log('film', e);
    throw e instanceof ApiError ? e : bad();
  }
  if (!target.buffer?.byteLength) throw bad();
  return new Blob([target.buffer], { type: mp4 ? 'video/mp4' : 'video/webm' });
}
