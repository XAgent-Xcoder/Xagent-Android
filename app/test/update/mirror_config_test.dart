// Update sources without a beta channel token: our copy of the release files
// on agent.xcodex.vip first, then GitHub and its accelerators, the GitHub API
// last; never the beta channel. The copy can be moved or dropped at build time
// (DSH_UPDATE_MIRROR).

import 'dart:convert';

import 'package:dsh_app/update/checker.dart';
import 'package:dsh_app/update/release.dart';
import 'package:dsh_app/update/update_config.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

const _api = 'https://api.github.com/repos/XAgent-Xcoder/Xagent-Android/releases/latest';
const _apk = 'xagent-0.9.0-arm64.apk';
const _githubApk = 'https://github.com/XAgent-Xcoder/Xagent-Android/releases/download/v0.9.0/$_apk';
const _manifest = 'https://github.com/XAgent-Xcoder/Xagent-Android/releases/latest/download/update.json';
const _dlFeed = 'https://agent.xcodex.vip/update.json';
const _dlApk = 'https://agent.xcodex.vip/download/0.9.0/$_apk';
const _mirror = 'https://dl.example.com';
const _mirrorFeed = '$_mirror/update.json';
const _mirrorApk = '$_mirror/download/0.9.0/$_apk';

void main() {
  group('defaults', () {
    final sources = buildUpdateSources();

    test('GitHub and the accelerators first, then agent.xcodex.vip, the API last; no beta channel', () {
      expect(sources.channel, isNull);
      expect(sources.feed.toString(), _dlFeed);
      expect(sources.mirrors.map((m) => m.id), ['github', 'ghfast', 'gh-proxy', 'dshgo']);
      final endpoints = sources.metadataEndpoints();
      expect(endpoints.map((e) => e.id), ['manifest:github', 'manifest:ghfast', 'manifest:gh-proxy', 'feed', 'api']);
      expect(endpoints.map((e) => e.url.toString()).take(3), [_manifest, 'https://ghfast.top/$_manifest', 'https://gh-proxy.com/$_manifest']);
      expect(endpoints.every((e) => e.headers.isEmpty), isTrue);
      final urls = sources.downloadUrls([Uri.parse(_githubApk)]);
      expect(urls.map((u) => u.url.toString()), [
        _githubApk,
        'https://ghfast.top/$_githubApk',
        'https://gh-proxy.com/$_githubApk',
        _dlApk,
      ]);
      expect(urls.first.label, 'GitHub');
      expect(urls.every((u) => u.headers.isEmpty), isTrue);
      // With a single host, "no beta channel" is "no endpoint under /beta/".
      expect([for (final e in endpoints) e.url.path], isNot(contains(predicate((String p) => p.startsWith('/beta/')))));
    });

    test('the shipped configuration (no token in tests) is the same', () {
      final shipped = defaultUpdateSources();
      expect(shipped.channel, isNull);
      expect(shipped.feed.toString(), _dlFeed);
      expect(shipped.metadataEndpoints().map((e) => e.id), sources.metadataEndpoints().map((e) => e.id));
      expect(shipped.mirrors.map((m) => m.id), sources.mirrors.map((m) => m.id));
    });

    test('the API is not moved ahead by having answered last time; the others are', () {
      expect(sources.metadataEndpoints(preferred: 'api').map((e) => e.id).first, 'manifest:github');
      expect(sources.metadataEndpoints(preferred: 'api').last.id, 'api');
      expect(sources.metadataEndpoints(preferred: 'manifest:gh-proxy').map((e) => e.id), [
        'manifest:gh-proxy',
        'manifest:github',
        'manifest:ghfast',
        'feed',
        'api',
      ]);
    });

    test('GitHub update.json answers first; nothing else asked', () async {
      final http = FakeHttp({_manifest: (_, _) => textResponse(fixture('update.json'))});
      final result = await UpdateChecker(http: http, sources: sources).check(preferred: 'api');
      expect(http.urls, [_manifest]);
      final found = result as CheckFound;
      expect(found.endpoint.id, 'manifest:github');
    });

    test('GitHub is down: accelerators, then our update.json, then the API', () async {
      var http = FakeHttp({
        'https://ghfast.top/$_manifest': (_, _) => textResponse('Forbidden', status: 403),
        'https://gh-proxy.com/$_manifest': (_, _) => textResponse(fixture('update.json')),
      });
      var result = await UpdateChecker(http: http, sources: sources).check();
      expect((result as CheckFound).endpoint.id, 'manifest:gh-proxy');
      expect(http.urls, isNot(contains(_api)));

      final manifest = jsonEncode({
        'schema': 1,
        'version': '0.9.0+10251518',
        'tag': 'v0.9.0',
        'assets': {
          'arm64': {'name': _apk, 'size': 185254217, 'sha256': '1c' * 32, 'url': _dlApk},
        },
      });
      http = FakeHttp({_dlFeed: (_, _) => textResponse(manifest)});
      result = await UpdateChecker(http: http, sources: sources).check();
      expect(http.urls, [_manifest, 'https://ghfast.top/$_manifest', 'https://gh-proxy.com/$_manifest', _dlFeed]);
      final found = result as CheckFound;
      expect(found.endpoint.id, 'feed');
      final urls = sources.downloadUrls([found.release.apks[ApkFlavor.arm64]!.url, Uri.parse(_githubApk)]);
      expect(urls.map((u) => u.url.toString()).take(2), [_dlApk, _githubApk]);

      http = FakeHttp({_api: (_, _) => textResponse(fixture('github_release.json'))});
      result = await UpdateChecker(http: http, sources: sources).check();
      expect(http.urls, [_manifest, 'https://ghfast.top/$_manifest', 'https://gh-proxy.com/$_manifest', _dlFeed, _api]);
      expect((result as CheckFound).endpoint.id, 'api');
    });
  });

  group('another copy of the release files (DSH_UPDATE_MIRROR)', () {
    final sources = buildUpdateSources(mirror: '$_mirror/');

    test('GitHub comes first, custom mirror acts as fallback', () {
      expect(sources.feed.toString(), _mirrorFeed);
      expect(sources.mirrors.map((m) => m.id), ['github', 'ghfast', 'gh-proxy', 'dshgo']);
      final urls = sources.downloadUrls([Uri.parse(_githubApk)]);
      expect(urls.map((u) => u.url.toString()), [
        _githubApk,
        'https://ghfast.top/$_githubApk',
        'https://gh-proxy.com/$_githubApk',
        _mirrorApk,
      ]);
      expect(urls.last.label, 'dl.example.com');
    });

    test('a manifest from the mirror: its URL first, no duplicate', () {
      final urls = sources.downloadUrls([Uri.parse(_mirrorApk), Uri.parse(_githubApk)]);
      expect(urls.map((u) => u.url.toString()), [
        _mirrorApk,
        _githubApk,
        'https://ghfast.top/$_githubApk',
        'https://gh-proxy.com/$_githubApk',
      ]);
    });

    test('whatever worked last still moves to the front', () {
      final urls = sources.downloadUrls([Uri.parse(_githubApk)], preferredMirror: 'dshgo');
      expect(urls.first.url.toString(), _mirrorApk);
      expect(urls[1].url.toString(), _githubApk);
    });

    test('checksums fall back to the mirror too', () {
      final sums = githubReleaseAsset('v0.9.0', checksumsName);
      expect(sources.downloadUrls([sums]).last.url.toString(), '$_mirror/download/0.9.0/SHA256SUMS');
    });

    test('the mirror answers when GitHub is unreachable', () async {
      final manifest = jsonEncode({
        'schema': 1,
        'version': '0.9.0+10251518',
        'tag': 'v0.9.0',
        'assets': {
          'arm64': {'name': _apk, 'size': 185254217, 'sha256': '1c' * 32, 'url': _mirrorApk},
        },
      });
      final http = FakeHttp({_mirrorFeed: (_, _) => textResponse(manifest)});
      final result = await UpdateChecker(http: http, sources: sources).check();
      expect(http.urls, [_manifest, 'https://ghfast.top/$_manifest', 'https://gh-proxy.com/$_manifest', _mirrorFeed]);
      final found = result as CheckFound;
      expect(found.endpoint.id, 'feed');
      expect(found.release.apks[ApkFlavor.arm64]!.url.toString(), _mirrorApk);
    });

    test('GitHub answers first even if mirror is down', () async {
      var http = FakeHttp({
        _mirrorFeed: (_, _) => textResponse('<html>502</html>', status: 502),
        _manifest: (_, _) => textResponse(fixture('update.json')),
      });
      var result = await UpdateChecker(http: http, sources: sources).check();
      expect(http.urls, [_manifest]);
      expect((result as CheckFound).endpoint.id, 'manifest:github');
    });
  });

  group('the mirror only maps tagged release files', () {
    final mirror = UpdateMirror.selfHosted(_mirror);

    test('tag → version directory', () {
      expect(
        mirror.rewrite(githubReleaseAsset('v1.3.0-beta.1', 'dsh-go-1.3.0-beta.1-x64.apk')).toString(),
        '$_mirror/download/1.3.0-beta.1/dsh-go-1.3.0-beta.1-x64.apk',
      );
    });

    test('nothing else', () {
      expect(mirror.rewrite(githubLatestAsset(updateManifestName)), isNull);
      expect(mirror.rewrite(githubReleaseAsset('0.9.0', _apk)), isNull);
      expect(mirror.rewrite(Uri.parse('https://github.com/someone/else/releases/download/v1.0.0/a.apk')), isNull);
      expect(mirror.rewrite(Uri.parse(_mirrorApk)), isNull);
    });
  });

  group('overrides', () {
    test('another feed; downloads still try GitHub first and copy as fallback', () {
      final sources = buildUpdateSources(feed: 'https://update.example.com/dsh/update.json');
      expect(sources.feed.toString(), 'https://update.example.com/dsh/update.json');
      expect(sources.metadataEndpoints().map((e) => e.id), [
        'manifest:github',
        'manifest:ghfast',
        'manifest:gh-proxy',
        'feed',
        'api',
      ]);
      expect(sources.mirrors.first.id, 'github');
      expect(sources.mirrors.last.id, 'dshgo');
      expect(buildUpdateSources(feed: '').feed, isNull);
      expect(buildUpdateSources(mirror: _mirror, feed: '').feed, isNull);
    });

    test('no copy at all: GitHub only, the API still last', () {
      final sources = buildUpdateSources(mirror: '');
      expect(sources.feed, isNull);
      expect(sources.mirrors.map((m) => m.id), ['github', 'ghfast', 'gh-proxy']);
      expect(sources.metadataEndpoints().map((e) => e.id), [
        'manifest:github',
        'manifest:ghfast',
        'manifest:gh-proxy',
        'api',
      ]);
    });

    test('accelerators replaced or dropped', () {
      expect(buildUpdateSources(accelerators: 'https://a.example/').mirrors.map((m) => m.id), [
        'github',
        'custom0',
        'dshgo',
      ]);
      expect(buildUpdateSources(accelerators: '').mirrors.map((m) => m.id), ['github', 'dshgo']);
    });
  });
}
