import 'package:barz/features/session/presentation/bloc/session_bloc.dart';
import 'package:barz/features/session/presentation/bloc/session_state.dart';
import 'package:barz/core/network/dio_network.dart';
import 'package:barz/core/utils/injections.dart';
import 'package:barz/features/bars/domain/repositories/abstract_bar_repository.dart';
import 'package:barz/features/cart/data/data_sources/cart_network_datasource.dart';
import 'package:barz/features/cart/data/repositories/cart_repository_impl.dart';
import 'package:barz/features/cart/domain/repositories/abstract_cart_repository.dart';
import 'package:barz/features/cart/domain/usecases/cart_usecase.dart';
import 'package:barz/features/cart/presentation/bloc/cart_bloc.dart';
import 'package:barz/features/cart/presentation/bloc/cart_event.dart';

Future<void> initCartInjection() async {
  getItInjector.registerLazySingleton<CartNetworkDataSource>(
    () => CartNetworkDataSource(
      dio: DioNetwork.appAPI,
      currentUserId: () =>
          getItInjector<SessionBloc>().state.currentSession?.user.id,
    ),
  );

  getItInjector.registerLazySingleton<AbstractCartRepository>(
    () => CartRepositoryImpl(
      networkDataSource: getItInjector<CartNetworkDataSource>(),
    ),
  );

  getItInjector.registerLazySingleton<CartUsecase>(
    () => CartUsecase(repository: getItInjector<AbstractCartRepository>()),
  );

  getItInjector.registerLazySingleton<CartBloc>(() {
    final bloc = CartBloc(
      cartUsecase: getItInjector<CartUsecase>(),
      barRepository: getItInjector<AbstractBarRepository>(),
    );
    // Cart and pending-order state belongs to one account: drop it when the
    // signed-in user changes or the session ends.
    final session = getItInjector<SessionBloc>();
    var owner = session.state.currentSession?.user.id;
    session.stream.listen((state) {
      final next = state.currentSession?.user.id;
      if (next != owner && owner != null) bloc.add(const CartEvent.resetCart());
      owner = next ?? (state is SessionLoggedOut ? null : owner);
    });
    return bloc;
  });
}
