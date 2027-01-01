import 'package:barz/features/bars/domain/models/bar_model.dart';
import 'package:barz/features/cart/presentation/cubit/venue_names_cubit.dart';
import 'package:dartz/dartz.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a thrown loader can be retried', () async {
    var attempts = 0;
    final cubit = VenueNamesCubit((id) async {
      if (++attempts == 1) throw const FormatException();
      return Right(
        BarModel(id: id, name: 'Bar', address: '', phoneNumber: '', email: ''),
      );
    });
    await cubit.resolve(7);
    expect(cubit.state, isEmpty);
    await cubit.resolve(7);
    expect(cubit.state[7], 'Bar');
    await cubit.close();
  });
}
