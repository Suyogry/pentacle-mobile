import { LiveVoiceController, EMPTY_LIVE_VOICE, liveVoiceError } from '../src/services/liveVoice';
import type { NativeLiveVoice, LiveVoiceState } from '../modules/pentacle-live-voice';

function fixture() {
  let listener: (state: LiveVoiceState) => void = () => {};
  const native = {
    getState: jest.fn(async () => ({ ...EMPTY_LIVE_VOICE, enabled: true })),
    configure: jest.fn(async () => ({ ...EMPTY_LIVE_VOICE, epoch: 1, configured: true })),
    forget: jest.fn(async () => ({ ...EMPTY_LIVE_VOICE, epoch: 5 })),
    start: jest.fn(async () => ({ ...EMPTY_LIVE_VOICE, epoch: 2, state: 'connecting' as const })),
    end: jest.fn(async () => ({ ...EMPTY_LIVE_VOICE, epoch: 4, state: 'closed' as const })),
    setMuted: jest.fn(async () => ({ ...EMPTY_LIVE_VOICE, epoch: 2, muted: true })),
    stopSpeaking: jest.fn(async () => ({ ...EMPTY_LIVE_VOICE, epoch: 2 })),
    addListener: jest.fn((_: string, receive: typeof listener) => { listener = receive; return { remove: jest.fn() }; }),
  } satisfies NativeLiveVoice;
  return { native, controller: new LiveVoiceController(() => native), emit: (state: Partial<LiveVoiceState>) => listener({ ...EMPTY_LIVE_VOICE, ...state }) };
}

test('requires an updated native binary without opening a fallback recorder', async () => {
  const controller = new LiveVoiceController(() => null);
  expect(await controller.initialize()).toBe(false);
  await expect(controller.start()).rejects.toThrow('native_update_required');
  await expect(controller.forget()).resolves.toBeUndefined();
});
test('setup never starts audio, credentials are never part of the public state', async () => {
  const { native, controller } = fixture();
  await controller.initialize(); await controller.configure(' https://home.example.test ', ' private-token ');
  expect(native.configure).toHaveBeenCalledWith('https://home.example.test', 'private-token', false);
  expect(native.start).not.toHaveBeenCalled();
  expect(JSON.stringify(controller.snapshot())).not.toContain('private-token');
});
test('explicit Tailscale mode omits any stale token from native setup', async () => {
  const { native, controller } = fixture();
  await controller.configure('https://home.example.test', 'old-token', true);
  expect(native.configure).toHaveBeenCalledWith('https://home.example.test', '', true);
});
test('ending audio fences out delayed state and does not send task cancellation', async () => {
  const { controller, native, emit } = fixture();
  await controller.initialize(); await controller.start(); await controller.end();
  emit({ epoch: 2, state: 'speaking' });
  expect(controller.snapshot().state).toBe('closed');
  expect(Object.keys(native)).not.toContain('cancelTask');
});
test('mute and stop-speaking remain separate native controls', async () => {
  const { controller, native } = fixture();
  await controller.initialize(); await controller.start();
  await controller.setMuted(true); await controller.stopSpeaking();
  expect(native.setMuted).toHaveBeenCalledWith(true);
  expect(native.stopSpeaking).toHaveBeenCalledTimes(1);
  expect(native.end).not.toHaveBeenCalled();
});
test('unknown native error text is redacted', () => {
  expect(liveVoiceError(new Error('private-token https://private.test'))).not.toMatch(/private-token|private\.test/);
  expect(liveVoiceError('audio_busy')).toContain('recording');
});
test('an unavailable conversation is actionable without an automatic retry', async () => {
  const { controller, native } = fixture();
  native.start.mockRejectedValueOnce(new Error('conversation_unavailable'));
  await expect(controller.start()).rejects.toThrow('conversation_unavailable');
  expect(native.start).toHaveBeenCalledTimes(1);
  expect(liveVoiceError('conversation_unavailable')).toContain('Start a new conversation');
});
