import 'package:intl/intl.dart';

String formatBrl(num value) =>
    NumberFormat.currency(locale: 'pt_BR', symbol: r'R$').format(value);
