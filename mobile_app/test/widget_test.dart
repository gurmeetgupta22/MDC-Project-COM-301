import 'package:flutter_test/flutter_test.dart';
import 'package:nagardristhi_mobile/main.dart';
import 'package:nagardristhi_mobile/services/location_service.dart';

void main() {
  testWidgets('NagarDristhi Mobile smoke test', (WidgetTester tester) async {
    await tester.pumpWidget(const NagarDristhiMobileApp());
    expect(find.text('NAGARDRISTHI'), findsOneWidget);
    LocationService().stopTracking();
    await tester.pumpAndSettle();
  });
}
