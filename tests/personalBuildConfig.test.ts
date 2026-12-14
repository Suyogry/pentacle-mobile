import defineConfig from '../app.config';
import type { ConfigContext } from 'expo/config';

// A free Apple personal team cannot sign the APNs entitlement. Such a build
// opts out of push entirely with apple.pushEnvironment: 'none'.
let mockPush: string | undefined;
jest.mock('sucrase/register/ts', () => ({}));
jest.mock('../pentacle.config.local.ts', () => ({
  __esModule: true,
  get default() { return { apple: { bundleId: 'com.example.pentacle', androidPackage: 'com.example.pentacle', easProjectId: 'synthetic',
    ...(mockPush ? { pushEnvironment: mockPush } : {}) }, backend: { wsUrl: 'wss://home.example.test' }, hosts: {} }; },
}));

const notifications = (plugins: unknown[] = []) => plugins.filter(p => (Array.isArray(p) ? p[0] : p) === 'expo-notifications');
function build() { return defineConfig({ config: {} } as ConfigContext); }
beforeEach(() => { mockPush = undefined; delete process.env.PENTACLE_PROD_BUILD; });

test('push stays on by default with a development entitlement', () => {
  const config = build();
  expect(config.ios?.entitlements?.['aps-environment']).toBe('development');
  expect(notifications(config.plugins)).toHaveLength(1);
  expect(config.plugins).not.toContain('./plugins/withoutPush');
  expect(config.extra?.pushEnvironment).toBe('development');
});
test('a personal build without push has no APNs entitlement or notifications plugin', () => {
  mockPush = 'none';
  const config = build();
  expect(config.ios?.entitlements).not.toHaveProperty('aps-environment');
  expect(notifications(config.plugins)).toHaveLength(0);
  expect(config.plugins).toContain('./plugins/withoutPush');
  expect(config.extra?.pushEnvironment).toBe('none');
});
test('an unknown push environment is refused', () => {
  mockPush = 'staging';
  expect(build).toThrow('apple.pushEnvironment');
});

test('the push removal plugin deletes the APNs entitlement Expo adds by default', async () => {
  const { withoutPush, mods } = { withoutPush: require('../plugins/withoutPush'), mods: {} as any };
  const config = withoutPush({ name: 'x', slug: 'x', mods });
  const result = await config.mods.ios.entitlements({ modResults: { 'aps-environment': 'development', other: true },
    modRequest: { nextMod: (c: any) => c, platform: 'ios', modName: 'entitlements' } });
  expect(result.modResults).toEqual({ other: true });
});
