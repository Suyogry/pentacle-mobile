import React from 'react';
import { act, fireEvent, render, screen } from '@testing-library/react-native';
import SettingsScreen from '../../../app/(tabs)/settings';
import usePentacleToken from '../../../src/hooks/usePentacleToken';
import useLimits, { useLimitsHealth } from '../../../src/hooks/useLimits';
import { usePentacleStreamActions, usePentacleStreamSelectorWhen } from '../../../src/services/pentacleStream';

const mockUseIsFocused = jest.fn(() => true);

jest.mock('@expo/vector-icons/FontAwesome', () => 'FontAwesome');
jest.mock('@react-navigation/native', () => ({ useIsFocused: () => mockUseIsFocused() }));
jest.mock('react-native-safe-area-context', () => ({ useSafeAreaInsets: () => ({ bottom: 0, left: 0, right: 0, top: 0 }) }));
jest.mock('expo-router', () => require('../../helpers/mocks/expoRouter').makeMock());
jest.mock('expo-constants', () => ({
  __esModule: true,
  default: {
    nativeAppVersion: '2.1.0',
    nativeBuildVersion: '1',
    expoConfig: {
      version: '2.1.0',
      ios: { buildNumber: '1' },
      extra: {},
    },
  },
}));
jest.mock('../../../src/hooks/usePentacleToken', () => jest.fn());
jest.mock('../../../src/components/voice/LiveVoiceSettings', () => {
  const { Text } = require('react-native');
  return { __esModule: true, default: () => <Text testID="live-voice-settings-marker">voice companion</Text> };
});
jest.mock('../../../src/hooks/useLimits', () => ({
  __esModule: true,
  default: jest.fn(),
  useLimitsHealth: jest.fn(),
}));
jest.mock('../../../src/services/pentacleStream', () => ({
  usePentacleStreamActions: jest.fn(),
  usePentacleStreamSelectorWhen: jest.fn(),
}));

beforeEach(() => {
  mockUseIsFocused.mockReturnValue(true);
  (usePentacleToken as jest.Mock).mockReturnValue({ isReady: true, token: 'test', clearToken: jest.fn() });
  (useLimits as jest.Mock).mockReturnValue([
    { id: 'claude', label: 'Claude', pct: 21, resets_at_iso: null, resets_text: 'Sunday' },
    { id: 'fable', label: 'Fable', pct: 31, resets_at_iso: null, resets_text: 'Sunday' },
    { id: 'codex', label: 'Codex', pct: 34, resets_at_iso: '2026-08-30T00:00:00Z', resets_text: 'Saturday' },
  ]);
  (useLimitsHealth as jest.Mock).mockReturnValue(null);
  (usePentacleStreamActions as jest.Mock).mockReturnValue({ reconnect: jest.fn() });
  (usePentacleStreamSelectorWhen as jest.Mock).mockReturnValue([{
    host: 'hostc',
    title: 'hostc',
    online: true,
    sessionCount: 1,
    statusLabel: 'Online',
    stats: null,
  }]);
});


test('an enrolled device still shows the voice companion setup', async () => {
  render(<SettingsScreen />);
  await act(async () => {});
  expect(screen.getByTestId('live-voice-settings-marker')).toBeTruthy();
});

test('an unenrolled device shows the voice companion setup', async () => {
  (usePentacleToken as jest.Mock).mockReturnValue({ isReady: true, token: null, clearToken: jest.fn() });
  render(<SettingsScreen />);
  await act(async () => {});
  expect(screen.getByTestId('live-voice-settings-marker')).toBeTruthy();
});
