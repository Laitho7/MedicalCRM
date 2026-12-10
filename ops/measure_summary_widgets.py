"""Compare mounted widget work against HEAD's original summary, locally."""
from pathlib import Path
import json
import subprocess

ROOT = Path(__file__).resolve().parents[1]
source = subprocess.check_output(["git", "show", "c5b10e03f61ad354a401e3c46306bdad0dbd1449:frontend/lib/main.dart"], cwd=ROOT).decode("utf-8")
legacy = source[source.index("class AdminMonthlySummaryPage extends StatefulWidget"):source.index("final _managementReportRevision")]
legacy = legacy.replace("AdminMonthlySummaryPage", "LegacySummaryPage").replace("_decodeApiJson", "decodeApiJson").replace("_decodeApiList", "decodeApiList").replace("_asInt", "apiInt")
fixture = (ROOT / "frontend/test/monthly_summary_activity_test.dart").read_text(encoding="utf-8")
fixture = fixture[fixture.index("Map<String, dynamic> _summary"):fixture.index("http.StreamedResponse _jsonResponse")]
test = r'''
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:frontend/core/api_client.dart';
import 'package:frontend/core/api_response_parser.dart';
import 'package:frontend/main.dart' show AdminMonthlySummaryPage, AdminStatisticCard;
class FixtureClient extends http.BaseClient {
  int requests = 0;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requests++;
    final data = _summary(null);
    final metrics = data['metrics'] as Map;
    for (final kind in ['report','visit']) {
      metrics['daily_${kind}_counts'] = [for(var d=1;d<=30;d++) {'date':'2026-11-${d.toString().padLeft(2,'0')}', 'count': d%4}];
      metrics['weekly_${kind}_counts'] = [for(var d=1;d<=29;d+=7) {'week_start':'2026-11-${d.toString().padLeft(2,'0')}', 'week_end':'2026-11-${(d+6).clamp(1,30).toString().padLeft(2,'0')}', 'count': 10}];
    }
    final rep = (data['results'] as List).first as Map;
    data['results'] = [for(var n=1;n<=40;n++) {...rep, 'representative_id':n, 'representative_name':'Representative $n'}];
    return http.StreamedResponse(Stream.value(utf8.encode(jsonEncode(data))),200);
  }
}
void main() {
  for(final legacy in [true,false,true,false,true,false]) {
    testWidgets('render benchmark $legacy', (tester) async {
      tester.view.physicalSize = const Size(390,844);
      tester.view.devicePixelRatio = 1;
      final client = FixtureClient();
      apiClient = ApiClient(client:client)..token='synthetic';
      final watch = Stopwatch()..start();
      await tester.pumpWidget(MaterialApp(home: legacy ? const LegacySummaryPage() : const AdminMonthlySummaryPage()));
      await tester.pumpAndSettle();
      watch.stop();
      final position = tester.state<ScrollableState>(find.byType(Scrollable).first).position;
      print('SUMMARY_RENDER:${jsonEncode({'version':legacy?'before':'after','width':390,'mounted_elements':tester.allElements.length,'render_objects':tester.allRenderObjects.toSet().length,'scroll_extent':position.maxScrollExtent,'initial_pump_wall_ms':watch.elapsedMilliseconds,'requests':client.requests})}');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
  }
}
'''
target = ROOT / "frontend/test/generated_summary_render_benchmark_test.dart"
if target.exists():
    raise RuntimeError("Refusing to overwrite an existing generated benchmark")
try:
    target.write_text(test + fixture + legacy, encoding="utf-8")
    result = subprocess.run([r"C:\src\flutter\bin\flutter.bat", "test", str(target), "--reporter", "expanded"], cwd=ROOT / "frontend", capture_output=True, text=True)
    print(result.stdout)
    print(result.stderr)
    result.check_returncode()
    rows = [json.loads(line.split("SUMMARY_RENDER:", 1)[1]) for line in result.stdout.splitlines() if "SUMMARY_RENDER:" in line]
    (ROOT / "docs/activity-summary-rendering.json").write_text(json.dumps(rows, indent=2))
finally:
    target.unlink(missing_ok=True)
