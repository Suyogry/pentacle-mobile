import { nativeLiveVoice, type LiveVoiceState, type NativeLiveVoice } from '../../modules/pentacle-live-voice';

export const EMPTY_LIVE_VOICE: LiveVoiceState = {
  protocol: 1, epoch: 0, enabled: false, configured: false, origin: null, auth_mode: null, state: 'idle', muted: false,
  backend_connected: false, reason: null, session_id: null, conversation_id: null, updates: [], pending_decision: null,
};
export const liveVoiceIsActive = (state: LiveVoiceState) => state.audio_releasing === true || ['starting', 'connecting', 'listening', 'speaking'].includes(state.state);

/** No tool/daemon protocol here. The native owner controls audio independently
 * of the mounted settings screen; snapshots are generation-fenced. */
export class LiveVoiceController {
  private state: LiveVoiceState = EMPTY_LIVE_VOICE;
  private listeners = new Set<() => void>();
  private subscription: { remove(): void } | null = null;
  constructor(private module: () => NativeLiveVoice | null = nativeLiveVoice) {}
  snapshot = () => this.state;
  subscribe = (listener: () => void) => { this.listeners.add(listener); return () => { this.listeners.delete(listener); }; };
  private accept = (state: LiveVoiceState) => {
    if (!state || state.protocol !== 1 || !Number.isSafeInteger(state.epoch) || state.epoch < this.state.epoch) return;
    this.state = state; this.listeners.forEach(listener => listener());
  };
  async initialize() {
    const native = this.module();
    if (!native) return false;
    if (!this.subscription) this.subscription = native.addListener('stateChanged', this.accept);
    this.accept(await native.getState()); return true;
  }
  private async invoke(action: (native: NativeLiveVoice) => Promise<LiveVoiceState>) {
    const native = this.module(); if (!native) throw new Error('native_update_required');
    this.accept(await action(native)); return this.state;
  }
  configure(origin: string, token: string, useTailnetIdentity = false) {
    return this.invoke(native => native.configure(origin.trim(), useTailnetIdentity ? '' : token.trim(), useTailnetIdentity));
  }
  start() { return this.invoke(native => native.start()); }
  end() { return this.invoke(native => native.end()); }
  setMuted(value: boolean) { return this.invoke(native => native.setMuted(value)); }
  stopSpeaking() { return this.invoke(native => native.stopSpeaking()); }
  async forget() { if (this.module()) await this.invoke(native => native.forget()); }
}
export const liveVoice = new LiveVoiceController();
export const forgetLiveVoice = () => liveVoice.forget();

const errorMessages: Record<string, string> = {
  disabled: 'Enable the optional voice companion in this app build first.',
  native_update_required: 'Install a native app build with voice companion support.',
  setup_required: 'Enter your home server address and its web login token.',
  invalid_origin: 'Use only the HTTPS server origin, such as https://home.example.ts.net.',
  invalid_token: 'Enter the web host login token; keep the daemon and provider credentials on the server.',
  foreground_required: 'Unlock your iPhone and open Pentacle to finish setup.',
  keychain_unavailable: 'Unlock your iPhone, then try again.',
  microphone_denied: 'Allow Pentacle microphone access in iPhone Settings before starting.',
  audio_busy: 'Finish or discard the existing voice recording before starting live voice.',
  audio_failed: 'The audio route is unavailable. End the call or reconnect the car, then start again.',
  unauthorized: 'Check the web login token and the server’s native voice access settings.',
  server_not_ready: 'Check that the home server, voice provider, and persistent assistant are ready.',
  server_unavailable: 'Check Tailscale and your home server connection, then start again.',
  conversation_unavailable: 'This conversation is unavailable for this sign-in. Start a new conversation; accepted tasks keep running on your server.',
  protocol_mismatch: 'Update the phone and server to matching voice protocol versions.',
  connection_failed: 'The conversation disconnected. Work continues on the server; start again to reconnect.',
  connection_timeout: 'The connection timed out. Check the home server and network, then start again.',
  interrupted: 'Audio was interrupted. Start again when you are ready.',
};
export function liveVoiceError(value: unknown): string {
  const code = typeof value === 'string' ? value : value instanceof Error ? value.message : '';
  return errorMessages[code] ?? 'Voice is unavailable. Check your setup and try again.';
}
