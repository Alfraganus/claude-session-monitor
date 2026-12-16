import 'package:flutter_test/flutter_test.dart';
import 'package:session_monitor/data/updater.dart';

const name = 'SessiyaMonitori-Setup-1.2.0-x64.exe';
final hash = 'a' * 64;

Map<String, Object?> release({String tag = 'v1.2.0', String? url, String? digest}) => {
  'tag_name': tag,
  'assets': [
    {'name': 'manba.zip', 'browser_download_url': 'https://github.com/x/manba.zip', 'digest': 'sha256:$hash'},
    {'name': name, 'browser_download_url': url ?? 'https://github.com/x/$name', 'digest': digest ?? 'sha256:$hash'},
  ],
};

void main() {
  test('versiyalar son sifatida solishtiriladi', () {
    expect(isNewer('1.0.10', '1.0.9'), isTrue);
    expect(isNewer('2.0.0', '1.9.9'), isTrue);
    expect(isNewer('1.0.0', '1.0.0'), isFalse);
    expect(isNewer('1.0.9', '1.1.0'), isFalse);
  });

  test('installer va uning nazorat yig\'indisi topiladi', () {
    final r = parseRelease(release())!;
    expect((r.version, r.url.toString(), r.sha256), ('1.2.0', 'https://github.com/x/$name', hash));
  });

  test('shubhali yoki tushunarsiz reliz rad etiladi', () {
    expect(parseRelease(release(url: 'https://begona.example/$name')), isNull);
    expect(parseRelease(release(url: 'http://github.com/x/$name')), isNull);
    expect(parseRelease(release(digest: '')), isNull);
    expect(parseRelease(release(tag: 'beta')), isNull);
    expect(parseRelease({'message': 'Not Found'}), isNull);
  });
}
