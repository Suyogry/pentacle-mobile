import React from 'react';
import { act, fireEvent, render, waitFor } from '@testing-library/react-native';
import LiveVoiceSettings from '../src/components/voice/LiveVoiceSettings';

let mockEnabled = true;
let mockReceive = (_state: unknown) => {};
const mockState = { protocol: 1, epoch: 0, enabled: true, configured: false, origin: null, auth_mode: null, state: 'idle', muted: false,
  backend_connected: false, reason: null, session_id: null, conversation_id: null, updates: [], pending_decision: null };
const mockNative = {
  getState: jest.fn(async () => mockState),
  addListener: jest.fn((_name: string, listener: (state: unknown) => void) => { mockReceive = listener; return { remove: jest.fn() }; }),
  configure: jest.fn(async () => ({ ...mockState, epoch: 1, configured: true, origin: 'https://home.example.test' })),
  start: jest.fn(async () => ({ ...mockState, epoch: 2, configured: true, state: 'connecting' })),
  end: jest.fn(async () => ({ ...mockState, epoch: 3, configured: true, state: 'closed' })),
  forget: jest.fn(async () => ({ ...mockState, epoch: 4 })),
  setMuted: jest.fn(async () => ({ ...mockState, epoch: 2, configured: true, state: 'listening', muted: true })),
  stopSpeaking: jest.fn(async () => ({ ...mockState, epoch: 2, configured: true, state: 'listening' })),
};
jest.mock('../src/config/local', () => ({ voiceCompanionEnabled: () => mockEnabled }));
jest.mock('../modules/pentacle-live-voice', () => ({ nativeLiveVoice: () => mockNative }));

test('optional setup is explicit, clears token input, and ending does not require leaving settings', async () => {
  const ui = render(<LiveVoiceSettings />);
  await waitFor(() => expect(mockNative.getState).toHaveBeenCalled());
  expect(ui.getByText(/paid API sessions/)).toBeTruthy();
  expect(mockNative.start).not.toHaveBeenCalled();
  fireEvent.changeText(ui.getByLabelText('Voice server address'), 'https://home.example.test');
  fireEvent.changeText(ui.getByLabelText('Voice web login token'), 'private-setup-token');
  fireEvent.press(ui.getByText('Save voice setup'));
  await waitFor(() => expect(mockNative.configure).toHaveBeenCalledWith('https://home.example.test', 'private-setup-token', false));
  await waitFor(() => expect(ui.getByLabelText('Voice web login token').props.value).toBe(''));
  expect(mockNative.start).not.toHaveBeenCalled();
  fireEvent.press(ui.getByText('Start conversation'));
  await waitFor(() => expect(ui.getByText('End conversation')).toBeTruthy());
  fireEvent.press(ui.getByText('End conversation'));
  await waitFor(() => expect(ui.getByText('Start conversation')).toBeTruthy());
  act(() => mockReceive({ ...mockState, epoch: 4, configured: true, state: 'error', reason: 'conversation_unavailable' }));
  expect(ui.getByText('Start new conversation')).toBeTruthy();
  expect(ui.getByText(/accepted tasks keep running/)).toBeTruthy();
  expect(mockNative.start).toHaveBeenCalledTimes(1);
  mockNative.start.mockResolvedValueOnce({ ...mockState, epoch: 5, configured: true, state: 'connecting' });
  fireEvent.press(ui.getByText('Start new conversation'));
  await waitFor(() => expect(mockNative.start).toHaveBeenCalledTimes(2));
  ui.unmount();
  // Screen unmount has no end side effect: explicit control owns teardown.
  expect(mockNative.end).toHaveBeenCalledTimes(1);
});
test('default-off builds expose no voice controls or setup credential field', () => {
  mockEnabled = false;
  const ui = render(<LiveVoiceSettings />);
  expect(ui.queryByTestId('live-voice-settings')).toBeNull();
});
