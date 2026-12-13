import 'package:barz/features/payments/data/services/pagarme_card_tokenizer.dart';
import 'package:barz/features/payments/domain/services/card_tokenizer.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Dio dio;
  late List<RequestOptions> requests;

  setUp(() {
    requests = [];
    dio = Dio()
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            requests.add(options);
            handler.resolve(
              Response(requestOptions: options, data: {'id': 'token_fixture'}),
            );
          },
        ),
      );
    addTearDown(dio.close);
  });

  Future<String> tokenize(String publicKey) =>
      PagarmeCardTokenizer(dio: dio, publicKey: publicKey).tokenize(
        number: '4000 0000 0000 0010',
        holderName: 'Test Card',
        expMonth: 12,
        expYear: DateTime.now().year + 1,
        cvv: '123',
      );

  test('missing client configuration stops before any request', () async {
    await expectLater(
      tokenize(''),
      throwsA(
        isA<CardTokenizationException>().having(
          (error) => error.unavailable,
          'unavailable',
          isTrue,
        ),
      ),
    );
    expect(requests, isEmpty);
  });

  test(
    'configured client sends card tokenization directly to Pagar.me',
    () async {
      expect(await tokenize('pk_test_fixture'), 'token_fixture');
      final request = requests.single;
      expect(request.method, 'POST');
      expect(request.uri.host, 'api.pagar.me');
      expect(request.uri.path, '/core/v5/tokens');
      expect(request.uri.queryParameters, {'appId': 'pk_test_fixture'});
      expect(request.headers.containsKey('Authorization'), isFalse);
    },
  );
}
