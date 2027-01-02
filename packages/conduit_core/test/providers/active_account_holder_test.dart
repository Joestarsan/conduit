import 'package:checks/checks.dart';
import 'package:conduit_core/auth/auth_state_manager.dart';
import 'package:conduit_core/auth/openwebui_account_owner_marker.dart';
import 'package:conduit_core/database/account_storage_isolation.dart';
import 'package:conduit_core/models/user.dart';
import 'package:conduit_core/persistence/account_scoped_preferences.dart';
import 'package:conduit_core/persistence/persistence_keys.dart';
import 'package:conduit_core/persistence/preferences_store.dart';
import 'package:conduit_core/ports/key_value_store.dart';
import 'package:conduit_core/providers/app_providers.dart';
import 'package:conduit_core/services/optimized_storage_service.dart';
import 'package:riverpod/riverpod.dart';
import 'package:test/fake.dart';
import 'package:test/test.dart';

final class _Auth extends AuthStateManager {
  _Auth(this._first);

  final AuthState _first;

  @override
  Future<AuthState> build() async => _first;

  void publish(AuthState next) => state = AsyncData(next);
}

AuthState _in(String person, {String account = 'entry', String token = 't'}) =>
    AuthState(
      status: AuthStatus.authenticated,
      token: '$token-$person',
      account: account,
      user: User(
        id: person,
        username: person,
        email: '$person@example.com',
        role: 'user',
      ),
    );

/// The saved account: whose it was, until somebody else is written there.
final class _Saved extends Fake implements OptimizedStorageService {
  _Saved(this._userId);

  String? _userId;
  bool fails = false;

  @override
  Future<String?> bindAccountUser(String accountId, String userId) async {
    if (fails) throw StateError('locked');
    final before = _userId;
    _userId = userId;
    return before == userId ? null : before;
  }
}

const _ended = AuthState(status: AuthStatus.tokenExpired);

void main() {
  setUp(() {
    PreferencesStore.debugOverride(InMemoryKeyValueStore());
    addTearDown(PreferencesStore.debugReset);
  });

  final choice = accountScopedPreferenceKey(
    PreferenceKeys.defaultModel,
    'entry',
  );

  for (final (what, first, then, taken) in [
    ('the same person again', _in('linnet'), [_ended, _in('linnet')], false),
    ('a renewed token', _in('linnet'), [_in('linnet', token: 'u')], false),
    ('somebody else', _in('linnet'), [_ended, _in('wren')], true),
    ('somebody else at once', _in('linnet'), [_in('wren')], true),
    (
      'another account',
      _in('linnet'),
      [_ended, _in('wren', account: 'wrens')],
      false,
    ),
    // The app started with nobody signed in: the data is linnet's still.
    ('the same person after a start', _ended, [_in('linnet')], false),
    ('somebody else after a start', _ended, [_in('wren')], true),
  ]) {
    test('$what ${taken ? 'takes the account over' : 'changes nothing'}', () async {
      const store = PreferencesOpenWebUiAccountOwnerMarkerStore();
      await store.write(
        'entry',
        openWebUiAccountOwnerMarker(token: 't-linnet', userId: 'linnet')!,
      );
      await PreferencesStore.put(choice, 'linnets-model');
      final cleared = <String?>[];
      final container = ProviderContainer(
        overrides: [
          authStateManagerProvider.overrideWith(() => _Auth(first)),
          activeServerProvider.overrideWith((ref) async => null),
          hostSignedOutProvider.overrideWithValue(cleared.add),
        ],
      );
      addTearDown(container.dispose);
      await container.read(authStateManagerProvider.future);
      final before = container.read(activeAccountHolderProvider);
      final auth = container.read(authStateManagerProvider.notifier) as _Auth;
      for (final next in then) {
        auth.publish(next);
        await pumpEventQueue();
      }
      check(container.read(activeAccountHolderProvider) != before).equals(taken);
      check(PreferencesStore.getString(choice))
          .equals(taken ? null : 'linnets-model');
      check(cleared).deepEquals([if (taken) 'entry']);
    });
  }

  // A logout of older versions deleted the marker, and left the choices: the
  // saved account says whose they were, as the one who comes is written there.
  for (final (what, owner, marker, taken) in [
    ('somebody else', 'linnet', null, 1),
    ('the same person', 'wren', null, 0),
    ('nobody known', null, null, 0),
    ('somebody else, as the marker said', 'linnet', 'linnet', 1),
    // An earlier run took it over, and could not write the record.
    ('somebody the marker has forgotten', 'linnet', 'wren', 0),
  ]) {
    test('the saved account goes to wren from $what', () async {
      if (marker != null) {
        await const PreferencesOpenWebUiAccountOwnerMarkerStore().write(
          'entry',
          openWebUiAccountOwnerMarker(token: 't', userId: marker)!,
        );
      }
      await PreferencesStore.put(choice, 'linnets-model');
      final cleared = <String?>[];
      final saved = _Saved(owner);
      final container = ProviderContainer(
        overrides: [
          authStateManagerProvider.overrideWith(() => _Auth(_ended)),
          activeServerProvider.overrideWith((ref) async => null),
          optimizedStorageServiceProvider.overrideWithValue(saved),
          reviewerModeProvider.overrideWithValue(false),
          hostSignedOutProvider.overrideWithValue(cleared.add),
        ],
      );
      addTearDown(container.dispose);
      // As every host begins: nothing else has looked at the accounts yet.
      container.read(openWebUiAccountStorageIsolationProvider);
      check(container.read(activeAccountHolderProvider.exists)).isTrue();
      await container.read(authStateManagerProvider.future);
      (container.read(authStateManagerProvider.notifier) as _Auth).publish(
        _in('wren'),
      );
      final bind = container.read(openWebUiAccountUserBindProvider);
      // The next certification tries again what one could not write.
      saved.fails = true;
      await check(bind('entry', 'wren')).throws<StateError>();
      saved.fails = false;
      await bind('entry', 'wren');
      await pumpEventQueue();
      check(PreferencesStore.getString(choice))
          .equals(taken > 0 ? null : 'linnets-model');
      // Wren's own, from here on.
      await PreferencesStore.put(choice, 'wrens-model');
      await bind('entry', 'wren');
      await pumpEventQueue();
      check(PreferencesStore.getString(choice)).equals('wrens-model');
      check(container.read(activeAccountHolderProvider.notifier).of('entry'))
          .equals(taken);
      check(cleared).deepEquals([for (var i = 0; i < taken; i++) 'entry']);
    });
  }

  test('one write that comes late takes nothing from the next one', () async {
    final container = ProviderContainer(
      overrides: [
        authStateManagerProvider.overrideWith(() => _Auth(_ended)),
        activeServerProvider.overrideWith((ref) async => null),
        optimizedStorageServiceProvider.overrideWithValue(_Saved('linnet')),
        hostSignedOutProvider.overrideWithValue((_) {}),
      ],
    );
    addTearDown(container.dispose);
    await container.read(authStateManagerProvider.future);
    container.read(activeAccountHolderProvider);
    final auth = container.read(authStateManagerProvider.notifier) as _Auth;
    auth.publish(_in('wren'));
    auth.publish(_in('robin'));
    await pumpEventQueue();
    await PreferencesStore.put(choice, 'robins-model');
    await container.read(openWebUiAccountUserBindProvider)('entry', 'wren');
    await pumpEventQueue();
    check(PreferencesStore.getString(choice)).equals('robins-model');
  });
}
