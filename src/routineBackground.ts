import { openedPush } from './pushEncryption'
import KinwallNative from '../modules/kinwall-native'
import { Platform } from 'react-native'
import * as Notifications from 'expo-notifications'
import * as TaskManager from 'expo-task-manager'
import { refreshBackgroundRoutine } from './routineController'
import { runRoutineNotification } from './routineNotification'

const TASK = 'kinwall-routine-notification'
// Module-scope registration is also loaded by Expo on a headless notification launch.
// The message is only a hint; no app tokens, chore details or grant come from the payload.
if (Platform.OS === 'ios') {
  TaskManager.defineTask<Notifications.NotificationTaskPayload>(TASK, async ({ data, error }) => {
    if (error) return 2
    const payload = data as { data?: { sealed?: unknown } }
    if (payload?.data && typeof payload.data === 'object' && 'sealed' in payload.data) {
      const kinwall = openedPush(payload.data.sealed, 'routine-sync', KinwallNative?.openPush)
      return runRoutineNotification({ ...data, data: { kinwall } }, refreshBackgroundRoutine)
    }
    return runRoutineNotification(data, refreshBackgroundRoutine)
  })
  Notifications.registerTaskAsync(TASK).catch(() => {})
}
