import React, { useEffect, useState, useSyncExternalStore } from 'react';
import { Platform, Pressable, StyleSheet, Switch, Text, TextInput, View } from 'react-native';
import { voiceCompanionEnabled } from '../../config/local';
import { liveVoice, liveVoiceError, liveVoiceIsActive } from '../../services/liveVoice';

export default function LiveVoiceSettings() {
  if (Platform.OS !== 'ios' || !voiceCompanionEnabled()) return null;
  return <EnabledLiveVoiceSettings />;
}

function EnabledLiveVoiceSettings() {
  const state = useSyncExternalStore(liveVoice.subscribe, liveVoice.snapshot, liveVoice.snapshot);
  const [origin, setOrigin] = useState('');
  const [token, setToken] = useState('');
  const [tailnetIdentity, setTailnetIdentity] = useState(false);
  const [error, setError] = useState('');
  const [busy, setBusy] = useState(false);
  useEffect(() => {
    let mounted = true;
    void liveVoice.initialize().then(available => { if (mounted && !available) setError(liveVoiceError('native_update_required')); })
      .catch(() => { if (mounted) setError(liveVoiceError('keychain_unavailable')); });
    return () => { mounted = false; };
  }, []);
  useEffect(() => { if (state.origin) setOrigin(state.origin); }, [state.origin]);
  useEffect(() => { if (state.auth_mode) setTailnetIdentity(state.auth_mode === 'tailscale'); }, [state.auth_mode]);
  const run = async (action: () => Promise<unknown>) => {
    setBusy(true); setError('');
    try { await action(); } catch (failure) { setError(liveVoiceError(failure)); }
    finally { setBusy(false); }
  };
  const active = liveVoiceIsActive(state);
  return <View style={styles.panel} testID="live-voice-settings">
    <Text style={styles.title}>Voice companion</Text>
    <Text style={styles.text}>Talk to your home assistant while its agents work. Audio is processed by the configured cloud voice provider and uses paid API sessions. Your provider key stays on the home server.</Text>
    <Text style={styles.label}>Home server HTTPS address</Text>
    <TextInput accessibilityLabel="Voice server address" value={origin} onChangeText={setOrigin}
      placeholder="https://home.example.ts.net" placeholderTextColor="#788399" autoCapitalize="none"
      autoCorrect={false} keyboardType="url" style={styles.input} editable={!active && !busy} />
    <View style={styles.actions}>
      <Text style={styles.label}>Use Tailscale identity</Text>
      <Switch accessibilityLabel="Use Tailscale identity" value={tailnetIdentity} disabled={active || busy}
        onValueChange={value => { setTailnetIdentity(value); setToken(''); }} />
    </View>
    {!tailnetIdentity && <><Text style={styles.label}>Web host login token</Text>
    <TextInput accessibilityLabel="Voice web login token" value={token} onChangeText={setToken}
      secureTextEntry autoCapitalize="none" autoCorrect={false} textContentType="none"
      placeholder="Enter privately; never the daemon token" placeholderTextColor="#788399"
      style={styles.input} editable={!active && !busy} /></>}
    {tailnetIdentity && <Text style={styles.note}>Use this only when the home web host uses Tailscale identity authentication. Your Tailscale app must be connected; no login token is sent.</Text>}
    <Pressable accessibilityRole="button" disabled={busy || active || !origin.trim() || (!tailnetIdentity && !token.trim())}
      style={styles.button} onPress={() => { void run(async () => { try { await liveVoice.configure(origin, token, tailnetIdentity); } finally { setToken(''); } }); }}>
      <Text style={styles.buttonText}>Save voice setup</Text>
    </Pressable>
    <Text accessibilityLiveRegion="polite" style={styles.text}>
      {state.audio_releasing ? 'Finishing audio shutdown' : state.configured ? `Voice: ${state.state}${state.muted ? ' · microphone muted' : ''}` : 'Voice needs setup'}
      {active && !state.backend_connected ? ' · checking home assistant' : ''}
    </Text>
    <View style={styles.actions}>
      {!active ? <Action text={state.reason === 'conversation_unavailable' ? 'Start new conversation' : 'Start conversation'} disabled={busy || !state.configured} onPress={() => void run(() => liveVoice.start())} /> : <>
        <Action text={state.muted ? 'Unmute mic' : 'Mute mic'} disabled={busy} onPress={() => void run(() => liveVoice.setMuted(!state.muted))} />
        <Action text="Stop speaking" disabled={busy} onPress={() => void run(() => liveVoice.stopSpeaking())} />
        <Action text="End conversation" disabled={busy} onPress={() => void run(() => liveVoice.end())} />
      </>}
      <Action text="Forget voice setup" disabled={busy || !state.configured} onPress={() => void run(() => liveVoice.forget())} />
    </View>
    {!!(error || state.reason) && <Text accessibilityRole="alert" style={styles.error}>{error || liveVoiceError(state.reason)}</Text>}
    {state.updates.slice(-3).map((update, index) => <Text key={`${update.id}-${index}`} style={styles.text}>{update.text}</Text>)}
    <Text style={styles.note}>Ending voice stops the microphone and paid voice session. Accepted tasks keep running on your server. Starting again restores the conversation. CarPlay is available only in an entitled native build.</Text>
  </View>;
}
function Action({ text, disabled, onPress }: { text: string; disabled: boolean; onPress: () => void }) {
  return <Pressable accessibilityRole="button" accessibilityState={{ disabled }} disabled={disabled}
    onPress={onPress} style={[styles.button, disabled && { opacity: 0.45 }]}><Text style={styles.buttonText}>{text}</Text></Pressable>;
}
const styles = StyleSheet.create({
  panel: { padding: 16, gap: 12, marginVertical: 16, borderRadius: 12, borderWidth: 1, borderColor: '#35445d', backgroundColor: '#152034' },
  title: { color: '#eef3ff', fontSize: 20, fontWeight: '600' },
  text: { color: '#d0d9eb', fontSize: 15, lineHeight: 22 },
  label: { color: '#d0d9eb', fontSize: 14 },
  input: { color: '#eef3ff', borderWidth: 1, borderColor: '#526681', borderRadius: 8, padding: 12, minHeight: 46 },
  actions: { flexDirection: 'row', flexWrap: 'wrap', gap: 10 },
  button: { backgroundColor: '#29496b', borderRadius: 8, padding: 12, minHeight: 44, justifyContent: 'center' },
  buttonText: { color: '#f0f7ff', fontSize: 15 },
  error: { color: '#ffaaa7', lineHeight: 22 },
  note: { color: '#a4b1c8', fontSize: 13, lineHeight: 19 },
});
