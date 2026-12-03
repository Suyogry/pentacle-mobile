import defineConfig from '../app.config';
import type { ConfigContext } from 'expo/config';

let mockFeatures: Record<string, unknown> | undefined;
// Jest transforms this explicitly mocked TypeScript config itself. Registering
// Sucrase's process-wide require hook conflicts with a fresh Jest transform
// cache; the separate Expo export gate exercises the real config loader.
jest.mock('sucrase/register/ts', () => ({}));
jest.mock('../pentacle.config.local.ts', () => ({
  __esModule: true,
  get default() { return { apple: { bundleId: 'com.example.pentacle', androidPackage: 'com.example.pentacle', easProjectId: 'synthetic' },
    backend: { wsUrl: 'wss://home.example.test' }, hosts: {}, features: mockFeatures }; },
}));

function build() { return defineConfig({ config: {} } as ConfigContext); }
beforeEach(() => { mockFeatures = undefined; });
test('default build has neither live voice activation nor a CarPlay entitlement', () => {
  const config = build();
  expect(config.ios?.infoPlist?.PentacleVoiceCompanionEnabled).toBe(false);
  expect(config.ios?.entitlements).not.toHaveProperty('com.apple.developer.carplay-voice-based-conversation');
});
test('phone-only live voice does not opt into CarPlay', () => {
  mockFeatures = { voiceCompanion: true };
  const config = build();
  expect(config.ios?.infoPlist?.PentacleVoiceCompanionEnabled).toBe(true);
  expect(config.ios?.entitlements).not.toHaveProperty('com.apple.developer.carplay-voice-based-conversation');
});
test('CarPlay requires voice and adds only its explicit scene/entitlement opt-in', () => {
  mockFeatures = { carPlayVoice: true };
  expect(build).toThrow('requires features.voiceCompanion');
  mockFeatures = { voiceCompanion: true, carPlayVoice: true };
  const config = build();
  expect(config.ios?.entitlements?.['com.apple.developer.carplay-voice-based-conversation']).toBe(true);
  expect(config.plugins).toContainEqual(['./plugins/withSceneLifecycle', { carPlayVoice: true }]);
  expect(config.ios?.infoPlist?.NSFaceIDUsageDescription).toContain('Face ID');
});
