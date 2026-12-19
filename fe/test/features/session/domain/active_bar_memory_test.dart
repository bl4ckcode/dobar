import 'package:barz/core/rbac/rbac.dart';
import 'package:barz/features/authentication/domain/usecases/login_usecase.dart';
import 'package:barz/features/session/domain/models/bar_access.dart';
import 'package:barz/features/session/domain/repositories/active_bar_store.dart';
import 'package:barz/features/session/domain/repositories/session_repository.dart';
import 'package:barz/features/session/domain/usecases/session_usecase.dart';
import 'package:barz/features/session/presentation/bloc/session_bloc.dart';
import 'package:barz/features/session/presentation/bloc/session_event.dart';
import 'package:barz/features/session/presentation/bloc/session_state.dart';
import 'package:barz/features/user/domain/models/user_model.dart';
import 'package:barz/features/user/domain/repositories/abstract_user_repository.dart';
import 'package:dartz/dartz.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class _SessionRepository extends Mock implements SessionRepository {}

class _UserRepository extends Mock implements UserRepository {}

class _LoginUsecase extends Mock implements LoginUsecase {}

class _MemoryStore implements ActiveBarStore {
  final values = <int, int>{};
  bool failing = false;

  @override
  Future<int?> read(int userId) async {
    if (failing) throw StateError('storage unavailable');
    return values[userId];
  }

  @override
  Future<void> write(int userId, int barId) async {
    if (failing) throw StateError('storage unavailable');
    values[userId] = barId;
  }
}

const porcao = BarAccess(
  barId: 18,
  barName: 'Porcão BH',
  role: BarRole.owner,
  permissions: {},
);
const savassi = BarAccess(
  barId: 17,
  barName: 'Ponto Savassi',
  role: BarRole.owner,
  permissions: {},
);

void main() {
  late _UserRepository users;
  late _SessionRepository sessions;
  late _MemoryStore store;
  late SessionUsecase usecase;

  setUp(() {
    users = _UserRepository();
    sessions = _SessionRepository();
    store = _MemoryStore();
    when(users.getCurrentUser).thenAnswer((_) async => Right(UserModel(id: 6)));
    when(
      sessions.getMyBars,
    ).thenAnswer((_) async => const Right([porcao, savassi]));
    when(
      sessions.getPendingInvitations,
    ).thenAnswer((_) async => const Right([]));
    usecase = SessionUsecase(
      sessionRepository: sessions,
      userRepository: users,
      activeBarStore: store,
    );
  });

  Future<int?> initialBarId() async => (await usecase.initializeSession())
      .getOrElse(() => throw StateError('unexpected failure'))
      .activeBar
      ?.barId;

  test('reopens the venue the user last worked in', () async {
    store.values[6] = 17;
    expect(await initialBarId(), 17);
  });

  test('falls back to the first venue without a usable memory', () async {
    expect(await initialBarId(), 18);
    store.values[6] = 99; // access to that venue was removed
    expect(await initialBarId(), 18);
    store.failing = true;
    expect(await initialBarId(), 18);
  });

  test('another account never reopens this user\'s venue', () async {
    store.values[7] = 17;
    expect(await initialBarId(), 18);
  });

  test('switching venue is remembered for the next load', () async {
    final bloc = SessionBloc(
      sessionUsecase: usecase,
      loginUsecase: _LoginUsecase(),
    );
    addTearDown(bloc.close);
    await bloc.initializeForEntry();
    bloc.add(const SessionEvent.switchActiveBar(barId: 17));
    await bloc.stream.firstWhere(
      (s) => s is SessionReady && s.session.activeBar?.barId == 17,
    );
    await pumpEventQueue();
    expect(store.values[6], 17);
    expect(await initialBarId(), 17);
  });
}
