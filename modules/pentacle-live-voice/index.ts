import { requireOptionalNativeModule } from 'expo-modules-core';

export type LiveVoiceState = {
  protocol: 1;
  epoch: number;
  enabled: boolean;
  configured: boolean;
  origin: string | null;
  auth_mode: 'token' | 'tailscale' | null;
  state: 'idle' | 'starting' | 'connecting' | 'listening' | 'speaking' | 'interrupted' | 'closed' | 'error';
  muted: boolean;
  audio_releasing?: boolean;
  backend_connected: boolean;
  reason: string | null;
  session_id: string | null;
  conversation_id: string | null;
  updates: { id: string; kind: string; text: string; state?: string }[];
  pending_decision: Record<string, unknown> | null;
};
export type NativeLiveVoice = {
  getState(): Promise<LiveVoiceState>;
  configure(origin: string, token: string, useTailnetIdentity: boolean): Promise<LiveVoiceState>;
  forget(): Promise<LiveVoiceState>;
  start(): Promise<LiveVoiceState>;
  end(): Promise<LiveVoiceState>;
  setMuted(value: boolean): Promise<LiveVoiceState>;
  stopSpeaking(): Promise<LiveVoiceState>;
  addListener(name: 'stateChanged', listener: (state: LiveVoiceState) => void): { remove(): void };
};
export function nativeLiveVoice(): NativeLiveVoice | null {
  return requireOptionalNativeModule<NativeLiveVoice>('PentacleLiveVoice');
}
