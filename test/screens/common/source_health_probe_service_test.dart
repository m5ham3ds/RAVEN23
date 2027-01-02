import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raven23/screens/common/source_health_probe_service.dart';
import 'package:raven23/video_providers/unified/quickjs/quickjs_provider_runtime.dart';
import 'package:raven23/video_providers/unified/source_host_policy.dart';
import 'package:raven23/video_providers/unified/source_manifest.dart';

class _FakeQuickJsProviderRuntime extends QuickJsProviderRuntime {
  final searchedCategories = <String>[];
  final searchedTerms = <String>[];
  final requestedStreamUrls = <String>[];
  final searchResultsByQuery = <String, List<Map<String, Object?>>>{};
  final searchFailuresByCategory = <String, Object>{};
  final videoSourcesByListingUrl =
      <String, List<Map<String, Object?>>>{};

  @override
  Future<dynamic> call(
    SourceManifest source,
    String method,
    List<Object?> arguments, {
    Duration timeout = const Duration(seconds: 65),
    CancelToken? cancelToken,
  }) async {
    switch (method) {
      case 'getInfo':
        return <String, Object?>{'name': source.name};
      case 'search':
        final query = arguments[0] as String;
        final options = arguments[2] as Map<String, dynamic>;
        searchedTerms.add(query);
        final category = options['category'] as String;
        searchedCategories.add(category);
        final searchFailure = searchFailuresByCategory[category];
        if (searchFailure != null) throw searchFailure;
        final configured = searchResultsByQuery[query];
        if (configured != null) return configured;
        return <Map<String, Object?>>[
          <String, Object?>{
            'id': 'sample-${options['category']}',
            'url': 'https://listing.example.com/${options['category']}',
            'title': 'Sample title',
          },
        ];
      case 'getDetail':
        return <String, Object?>{
          'episodes': <Map<String, Object?>>[
            <String, Object?>{'url': 'https://listing.example.com/episode-1'},
          ],
        };
      case 'getVideoSources':
        final listingUrl = arguments[0] as String;
        requestedStreamUrls.add(listingUrl);
        final configured = videoSourcesByListingUrl[listingUrl];
        if (configured != null) return configured;
        return <Map<String, Object?>>[
          <String, Object?>{
            'url': 'https://media.example.com/sample-720.m3u8',
            'quality': '720p',
            'container': 'm3u8',
            'kind': 'sub',
            'subtitles': <Map<String, Object?>>[
              <String, Object?>{
                'url': 'https://media.example.com/sample-en.vtt',
                'language': 'en',
              },
            ],
          },
          <String, Object?>{
            'url': 'https://media.example.com/sample-1080.mp4',
            'quality': '1080p',
            'container': 'mp4',
            'kind': 'dub',
          },
        ];
      default:
        throw UnsupportedError('Unexpected fake provider method: $method');
    }
  }

  @override
  void dispose() {}
}

void main() {
  test('runs three source probes concurrently and returns input order', () async {
    final gates = <String, Completer<SourceHealthCheckResult>>{
      for (final id in <String>['first', 'second', 'third', 'fourth'])
        id: Completer<SourceHealthCheckResult>(),
    };
    final started = <String>[];
    final service = _OrderedSourceHealthProbeService(
      gates: gates,
      started: started,
    );
    final sources = <SourceManifest>[
      for (final id in gates.keys)
        SourceManifest(
          id: id,
          name: id,
          repositoryUrl: 'https://example.com/index.json',
          engine: const SourceEngineDescriptor(
            rawType: 'javascript',
            kind: SourceEngineKind.javascript,
            endpoint: 'https://example.com/provider.js',
          ),
        ),
    ];

    final pending = service.checkVideoSources(sources);
    await Future<void>.delayed(Duration.zero);
    expect(started, <String>['first', 'second', 'third']);

    // Complete the third and second calls before the first. This must not
    // reorder the returned list or change the next pending input.
    gates['third']!.complete(_healthyResult(sources[2]));
    gates['second']!.complete(_healthyResult(sources[1]));
    await Future<void>.delayed(Duration.zero);
    expect(started, <String>['first', 'second', 'third', 'fourth']);
    gates['fourth']!.complete(_healthyResult(sources[3]));
    gates['first']!.complete(_healthyResult(sources[0]));

    final results = await pending;
    expect(
      results.map((result) => result.videoSource?.id),
      <String>['first', 'second', 'third', 'fourth'],
    );
    service.dispose();
  });

  test(
    'probes both movie and sub categories and captures stream diversity',
    () async {
      final runtime = _FakeQuickJsProviderRuntime();
      final adapter = _FakeHttpAdapter((request) {
        if (request.uri.path.endsWith('.m3u8')) return _response(200, '#EXTM3U\n#EXTINF:4.0,\nsample.ts\n#EXT-X-ENDLIST');
        if (request.uri.path.endsWith('.ts') || request.uri.path.endsWith('.mp4')) return _rangeResponse();
        return _response(404, 'not found');
      });
      final service = _probeWithAdapter(adapter, runtime: runtime);
      const source = SourceManifest(
        id: 'mixed-provider',
        name: 'Mixed Provider',
        repositoryUrl: 'https://example.com/index.json',
        tags: <String>['movies', 'series'],
        engine: SourceEngineDescriptor(
          rawType: 'javascript',
          kind: SourceEngineKind.javascript,
          endpoint: 'https://example.com/provider.js',
        ),
      );

      try {
        final result = await service.checkVideoSource(source);

        expect(runtime.searchedCategories, <String>['movie', 'sub']);
        expect(result.status, SourceHealthStatus.healthy);
        expect(result.reason, SourceHealthReason.streamsExtracted);
        expect(result.mediaTransportValidated, isTrue);
        expect(result.extractedStreamCount, 4);
        expect(result.qualityLabels, <String>['1080p', '720p']);
        expect(result.containerLabels, <String>['hls', 'mp4']);
        expect(result.audioKinds, <String>['dub', 'sub']);
        expect(result.subtitleTrackCount, 2);
        expect(result.categoryEvidence.keys, <String>['movies', 'series']);
        expect(result.categoryEvidence['movies']?.streamCount, 2);
        expect(result.categoryEvidence['series']?.streamCount, 2);
        expect(
          runtime.requestedStreamUrls,
          contains('https://listing.example.com/episode-1'),
        );

        final restored = SourceHealthCheckResult.fromJson(result.toJson());
        expect(restored.extractedStreamCount, result.extractedStreamCount);
        expect(restored.categoryEvidence['movies']?.qualityLabels, <String>[
          '1080p',
          '720p',
        ]);
      } finally {
        service.dispose();
      }
    },
  );

  test(
    'QuickJS health validation forwards sanitized stream request headers',
    () async {
      final runtime = _FakeQuickJsProviderRuntime()
        ..videoSourcesByListingUrl['https://listing.example.com/movie'] =
            <Map<String, Object?>>[
              <String, Object?>{
                'url': 'https://media.example.com/protected.mp4',
                'container': 'mp4',
                'headers': <String, String>{
                  'Referer': 'https://player.example/title/88001',
                  'Authorization': 'Bearer quickjs-token',
                  'Cookie': 'session=quickjs-cookie',
                  'User-Agent': 'QuickJS Health Fixture',
                  'Range': 'bytes=100-200',
                  'Host': 'spoofed.example',
                  'Connection': 'close',
                  'X-Bad-Value': 'bad\r\ninjected: yes',
                },
              },
            ];
      final adapter = _FakeHttpAdapter((request) {
        if (request.uri.path == '/protected.mp4') return _rangeResponse();
        return _response(404, 'not found');
      });
      final probe = _probeWithAdapter(adapter, runtime: runtime);
      const source = SourceManifest(
        id: 'quickjs-header-provider',
        name: 'QuickJS Header Provider',
        tags: <String>['movies'],
        engine: SourceEngineDescriptor(
          rawType: 'javascript',
          kind: SourceEngineKind.javascript,
          endpoint: 'https://example.com/provider.js',
        ),
      );

      try {
        final result = await probe.checkVideoSource(source);
        final mediaRequest = adapter.requests.singleWhere(
          (request) => request.uri.path == '/protected.mp4',
        );
        final headers = <String, String>{
          for (final entry in mediaRequest.headers.entries)
            entry.key.toLowerCase(): entry.value.toString(),
        };

        expect(result.status, SourceHealthStatus.healthy);
        expect(headers['referer'], 'https://player.example/title/88001');
        expect(headers['authorization'], 'Bearer quickjs-token');
        expect(headers['cookie'], 'session=quickjs-cookie');
        expect(headers['user-agent'], 'QuickJS Health Fixture');
        expect(headers['range'], 'bytes=0-0');
        expect(headers.containsKey('host'), isFalse);
        expect(headers.containsKey('connection'), isFalse);
        expect(headers.containsKey('x-bad-value'), isFalse);
      } finally {
        probe.dispose();
      }
    },
  );

  test(
    'QuickJS health validation strips custom headers on cross-origin redirects',
    () async {
      final runtime = _FakeQuickJsProviderRuntime()
        ..videoSourcesByListingUrl['https://listing.example.com/movie'] =
            <Map<String, Object?>>[
              <String, Object?>{
                'url': 'https://media.example.com/protected.mp4',
                'container': 'mp4',
                'headers': <String, String>{
                  'Authorization': 'Bearer quickjs-secret',
                  'Cookie': 'session=quickjs-secret',
                  'Referer': 'https://player.example/title/88002',
                  'User-Agent': 'QuickJS Health Fixture',
                  'X-Provider-Token': 'must-not-leak',
                },
              },
            ];
      final adapter = _FakeHttpAdapter((request) {
        if (request.uri.path == '/protected.mp4') {
          return _response(
            302,
            '',
            headers: <String, List<String>>{
              'location': <String>['https://edge.example/final.mp4'],
            },
          );
        }
        if (request.uri.path == '/final.mp4') return _rangeResponse();
        return _response(404, 'not found');
      });
      final probe = _probeWithAdapter(adapter, runtime: runtime);
      const source = SourceManifest(
        id: 'quickjs-redirect-header-provider',
        name: 'QuickJS Redirect Header Provider',
        tags: <String>['movies'],
        engine: SourceEngineDescriptor(
          rawType: 'javascript',
          kind: SourceEngineKind.javascript,
          endpoint: 'https://example.com/provider.js',
        ),
      );

      try {
        final result = await probe.checkVideoSource(source);
        final originalRequest = adapter.requests.singleWhere(
          (request) => request.uri.path == '/protected.mp4',
        );
        final redirectedRequest = adapter.requests.singleWhere(
          (request) => request.uri.path == '/final.mp4',
        );
        Map<String, String> normalizedHeaders(RequestOptions request) => {
          for (final entry in request.headers.entries)
            entry.key.toLowerCase(): entry.value.toString(),
        };
        final originalHeaders = normalizedHeaders(originalRequest);
        final redirectedHeaders = normalizedHeaders(redirectedRequest);

        expect(result.status, SourceHealthStatus.healthy);
        expect(originalHeaders['authorization'], 'Bearer quickjs-secret');
        expect(originalHeaders['cookie'], 'session=quickjs-secret');
        expect(originalHeaders['x-provider-token'], 'must-not-leak');
        expect(redirectedHeaders['authorization'], isNull);
        expect(redirectedHeaders['cookie'], isNull);
        expect(redirectedHeaders['referer'], isNull);
        expect(redirectedHeaders['user-agent'], isNull);
        expect(redirectedHeaders['x-provider-token'], isNull);
        expect(redirectedHeaders['range'], 'bytes=0-0');
      } finally {
        probe.dispose();
      }
    },
  );

  test(
    'QuickJS header sanitization rejects control bytes and folds duplicate names',
    () async {
      final runtime = _FakeQuickJsProviderRuntime()
        ..videoSourcesByListingUrl['https://listing.example.com/movie'] =
            <Map<String, Object?>>[
              <String, Object?>{
                'url': 'https://media.example.com/protected.mp4',
                'container': 'mp4',
                'headers': <String, String>{
                  'Referer': 'https://first.example/title',
                  'referer': 'https://last.example/title',
                  'X-Control-Start': 'badvalue',
                  'X-Control-Delete': 'badvalue',
                  'X-Allowed-Tab': 'left	right',
                  'X-Too-Large': List<String>.filled(2049, 'x').join(),
                  'X-Multibyte-Too-Large': List<String>.filled(513, '😀').join(),
                },
              },
            ];
      final adapter = _FakeHttpAdapter((request) {
        if (request.uri.path == '/protected.mp4') return _rangeResponse();
        return _response(404, 'not found');
      });
      final probe = _probeWithAdapter(adapter, runtime: runtime);
      const source = SourceManifest(
        id: 'quickjs-header-sanitizer-provider',
        name: 'QuickJS Header Sanitizer Provider',
        tags: <String>['movies'],
        engine: SourceEngineDescriptor(
          rawType: 'javascript',
          kind: SourceEngineKind.javascript,
          endpoint: 'https://example.com/provider.js',
        ),
      );

      try {
        final result = await probe.checkVideoSource(source);
        final request = adapter.requests.singleWhere(
          (item) => item.uri.path == '/protected.mp4',
        );
        final headers = <String, String>{
          for (final entry in request.headers.entries)
            entry.key.toLowerCase(): entry.value.toString(),
        };

        expect(result.status, SourceHealthStatus.healthy);
        expect(headers['referer'], 'https://last.example/title');
        expect(headers['x-allowed-tab'], 'left	right');
        expect(headers.containsKey('x-control-start'), isFalse);
        expect(headers.containsKey('x-control-delete'), isFalse);
        expect(headers.containsKey('x-too-large'), isFalse);
        expect(headers.containsKey('x-multibyte-too-large'), isFalse);
      } finally {
        probe.dispose();
      }
    },
  );

  test(
    'QuickJS header sanitization enforces provider header count and UTF-8 aggregate budget',
    () async {
      final countHeaders = <String, String>{
        'Authorization': 'Bearer count-budget',
        for (var i = 0; i < 20; i++) 'X-Count-$i': 'v',
        'Referer': 'https://late.example/title',
      };
      final runtime = _FakeQuickJsProviderRuntime()
        ..searchResultsByQuery['M'] = <Map<String, Object?>>[
          <String, Object?>{
            'id': 'count',
            'url': 'https://listing.example.com/count',
          },
        ]
        ..videoSourcesByListingUrl['https://listing.example.com/count'] =
            <Map<String, Object?>>[
              <String, Object?>{
                'url': 'https://media.example.com/count.mp4',
                'container': 'mp4',
                'headers': countHeaders,
              },
            ]
        ..videoSourcesByListingUrl['https://listing.example.com/aggregate'] =
            <Map<String, Object?>>[
              <String, Object?>{
                'url': 'https://media.example.com/aggregate.mp4',
                'container': 'mp4',
                'headers': <String, String>{
                  'X-Large-A': List<String>.filled(2000, 'a').join(),
                  'X-Large-B': List<String>.filled(2000, 'b').join(),
                  'X-Large-C': List<String>.filled(2000, 'c').join(),
                  'X-Large-D': List<String>.filled(2000, 'd').join(),
                  'X-Overflow': List<String>.filled(2000, 'o').join(),
                  'Authorization': 'Bearer still-kept',
                  'Referer': 'https://late-safe.example/title',
                },
              },
            ];
      final adapter = _FakeHttpAdapter((request) {
        if (request.uri.path.endsWith('.mp4')) return _rangeResponse();
        return _response(404, 'not found');
      });
      final probe = _probeWithAdapter(adapter, runtime: runtime);
      const countSource = SourceManifest(
        id: 'quickjs-header-count-provider',
        name: 'QuickJS Header Count Provider',
        tags: <String>['movies'],
        engine: SourceEngineDescriptor(
          rawType: 'javascript',
          kind: SourceEngineKind.javascript,
          endpoint: 'https://example.com/provider.js',
        ),
      );

      try {
        final countResult = await probe.checkVideoSource(countSource);
        final countRequest = adapter.requests.singleWhere(
          (item) => item.uri.path == '/count.mp4',
        );
        final countHeaders = <String, String>{
          for (final entry in countRequest.headers.entries)
            entry.key.toLowerCase(): entry.value.toString(),
        };
        final countNames = countHeaders.keys
            .where((name) => name.startsWith('x-count-'))
            .toList(growable: false);

        expect(countResult.status, SourceHealthStatus.healthy);
        expect(countHeaders['authorization'], 'Bearer count-budget');
        expect(countNames, hasLength(15));
        expect(countHeaders.containsKey('x-count-14'), isTrue);
        expect(countHeaders.containsKey('x-count-15'), isFalse);
        expect(countHeaders.containsKey('referer'), isFalse);

        const aggregateSource = SourceManifest(
          id: 'quickjs-header-aggregate-provider',
          name: 'QuickJS Header Aggregate Provider',
          tags: <String>['movies'],
          engine: SourceEngineDescriptor(
            rawType: 'javascript',
            kind: SourceEngineKind.javascript,
            endpoint: 'https://example.com/provider.js',
          ),
        );
        // Use the same QuickJS category/listing contract while replacing the
        // first listing URL with the aggregate-budget fixture.
        runtime.searchResultsByQuery['M'] = <Map<String, Object?>>[
          <String, Object?>{
            'id': 'aggregate',
            'url': 'https://listing.example.com/aggregate',
          },
        ];
        final aggregateResult = await probe.checkVideoSource(aggregateSource);
        final aggregateRequest = adapter.requests.singleWhere(
          (item) => item.uri.path == '/aggregate.mp4',
        );
        final aggregateHeaders = <String, String>{
          for (final entry in aggregateRequest.headers.entries)
            entry.key.toLowerCase(): entry.value.toString(),
        };

        expect(aggregateResult.status, SourceHealthStatus.healthy);
        expect(aggregateHeaders['authorization'], 'Bearer still-kept');
        expect(aggregateHeaders['referer'], 'https://late-safe.example/title');
        expect(aggregateHeaders.containsKey('x-overflow'), isFalse);
      } finally {
        probe.dispose();
      }
    },
  );

  test(
    'QuickJS retries an empty generic search with one bounded fallback query',
    () async {
      final runtime = _FakeQuickJsProviderRuntime()
        ..searchResultsByQuery['M'] = <Map<String, Object?>>[]
        ..searchResultsByQuery['A'] = <Map<String, Object?>>[
          <String, Object?>{
            'id': 'fallback-sample',
            'url': 'https://listing.example.com/fallback',
            'title': 'Fallback sample',
          },
        ];
      final adapter = _FakeHttpAdapter((request) {
        if (request.uri.path.endsWith('.m3u8')) {
          return _response(
            200,
            '#EXTM3U\n#EXTINF:4.0,\nsample.ts\n#EXT-X-ENDLIST',
          );
        }
        if (request.uri.path.endsWith('.ts') ||
            request.uri.path.endsWith('.mp4')) {
          return _rangeResponse();
        }
        return _response(404, 'not found');
      });
      final probe = _probeWithAdapter(adapter, runtime: runtime);
      const source = SourceManifest(
        id: 'fallback-provider',
        name: 'Fallback Provider',
        tags: <String>['movies'],
        engine: SourceEngineDescriptor(
          rawType: 'javascript',
          kind: SourceEngineKind.javascript,
          endpoint: 'https://example.com/provider.js',
        ),
      );

      try {
        final result = await probe.checkVideoSource(source);

        expect(runtime.searchedTerms, <String>['M', 'A']);
        expect(result.status, SourceHealthStatus.healthy);
        expect(result.categoryEvidence['movies']?.resultCount, 1);
        expect(result.categoryEvidence['movies']?.mediaTransportValidated, isTrue);
      } finally {
        probe.dispose();
      }
    },
  );

  test(
    'QuickJS checks a second real search result when the first sample media fails',
    () async {
      final runtime = _FakeQuickJsProviderRuntime()
        ..searchResultsByQuery['M'] = <Map<String, Object?>>[
          <String, Object?>{
            'id': 'first-title',
            'url': 'https://listing.example.com/first',
          },
          <String, Object?>{
            'id': 'second-title',
            'url': 'https://listing.example.com/second',
          },
        ]
        ..videoSourcesByListingUrl['https://listing.example.com/first'] =
            <Map<String, Object?>>[
              <String, Object?>{
                'url': 'https://media.example.com/broken.mp4',
                'quality': '720p',
                'container': 'mp4',
              },
            ]
        ..videoSourcesByListingUrl['https://listing.example.com/second'] =
            <Map<String, Object?>>[
              <String, Object?>{
                'url': 'https://media.example.com/working.mp4',
                'quality': '1080p',
                'container': 'mp4',
              },
            ];
      final adapter = _FakeHttpAdapter((request) {
        if (request.uri.path == '/broken.mp4') {
          return _response(404, 'sample item unavailable');
        }
        if (request.uri.path == '/working.mp4') return _rangeResponse();
        return _response(404, 'not found');
      });
      final probe = _probeWithAdapter(adapter, runtime: runtime);
      const source = SourceManifest(
        id: 'candidate-fallback-provider',
        name: 'Candidate Fallback Provider',
        tags: <String>['movies'],
        engine: SourceEngineDescriptor(
          rawType: 'javascript',
          kind: SourceEngineKind.javascript,
          endpoint: 'https://example.com/provider.js',
        ),
      );

      try {
        final result = await probe.checkVideoSource(source);

        expect(runtime.requestedStreamUrls, <String>[
          'https://listing.example.com/first',
          'https://listing.example.com/second',
        ]);
        expect(result.status, SourceHealthStatus.healthy);
        expect(result.mediaTransportValidated, isTrue);
        expect(result.extractedStreamCount, 1);
      } finally {
        probe.dispose();
      }
    },
  );

  test(
    'QuickJS stops later category searches after an authorization barrier',
    () async {
      final runtime = _FakeQuickJsProviderRuntime()
        ..searchFailuresByCategory['movie'] =
            Exception('HTTP error 401 Unauthorized');
      final probe = SourceHealthProbeService(quickJsRuntime: runtime);
      const source = SourceManifest(
        id: 'auth-blocked-provider',
        name: 'Auth Blocked Provider',
        tags: <String>['movies', 'series', 'anime'],
        engine: SourceEngineDescriptor(
          rawType: 'javascript',
          kind: SourceEngineKind.javascript,
          endpoint: 'https://example.com/provider.js',
        ),
      );

      try {
        final result = await probe.checkVideoSource(source);

        expect(runtime.searchedCategories, <String>['movie']);
        expect(result.status, SourceHealthStatus.needsConfiguration);
        expect(result.reason, SourceHealthReason.unauthorized);
        expect(result.httpStatusCode, 401);
        expect(result.categoryEvidence.keys, <String>['movies']);
        expect(
          result.categoryEvidence['movies']?.status,
          SourceHealthStatus.needsConfiguration,
        );
      } finally {
        probe.dispose();
      }
    },
  );

  test(
    'QuickJS stops later categories after a rate-limited media transport sample',
    () async {
      final runtime = _FakeQuickJsProviderRuntime()
        ..videoSourcesByListingUrl['https://listing.example.com/movie'] =
            <Map<String, Object?>>[
              <String, Object?>{
                'url': 'https://media.example.com/blocked.mp4',
                'quality': '720p',
                'container': 'mp4',
              },
            ];
      final adapter = _FakeHttpAdapter(
        (request) => _response(429, 'rate limited'),
      );
      final probe = _probeWithAdapter(adapter, runtime: runtime);
      const source = SourceManifest(
        id: 'rate-limited-provider',
        name: 'Rate Limited Provider',
        tags: <String>['movies', 'series'],
        engine: SourceEngineDescriptor(
          rawType: 'javascript',
          kind: SourceEngineKind.javascript,
          endpoint: 'https://example.com/provider.js',
        ),
      );

      try {
        final result = await probe.checkVideoSource(source);

        expect(runtime.searchedCategories, <String>['movie']);
        // Phase80 permits one bounded retry for an idempotent 429.
        // Phase83 must still avoid probing the next content category.
        expect(
          adapter.requests.map((request) => request.uri.path),
          <String>['/blocked.mp4', '/blocked.mp4'],
        );
        expect(result.status, SourceHealthStatus.temporarilyBlocked);
        expect(result.reason, SourceHealthReason.rateLimited);
        expect(result.httpStatusCode, 429);
        expect(result.categoryEvidence.keys, <String>['movies']);
        expect(
          result.categoryEvidence['movies']?.reason,
          SourceHealthReason.rateLimited,
        );
      } finally {
        probe.dispose();
      }
    },
  );

  test(
    'marks search-only matches for review when stream extraction fails',
    () async {
      const source = SourceManifest(
        id: 'series-provider',
        name: 'Series Provider',
        repositoryUrl: 'https://example.com/index.json',
        tags: <String>['series'],
        engine: SourceEngineDescriptor(
          rawType: 'javascript',
          kind: SourceEngineKind.javascript,
          endpoint: 'https://example.com/provider.js',
        ),
      );

      final failingRuntime = _SearchOnlyQuickJsProviderRuntime();
      final failingService = SourceHealthProbeService(
        quickJsRuntime: failingRuntime,
      );
      final result = await failingService.checkVideoSource(source);
      expect(result.status, SourceHealthStatus.partial);
      expect(result.reason, SourceHealthReason.streamExtractionFailed);
      expect(result.extractedStreamCount, 0);
      expect(
        result.categoryEvidence['series']?.status,
        SourceHealthStatus.partial,
      );
      expect(
        result.categoryEvidence['series']?.reason,
        SourceHealthReason.streamExtractionFailed,
      );
      failingService.dispose();
    },

  );

  test(
    'Stremio probes manifest, default catalogue and a compatible direct stream',
    () async {
      final adapter = _FakeHttpAdapter((request) {
        switch (request.uri.path) {
          case '/addon/manifest.json':
            return _jsonResponse(200, <String, dynamic>{
              'id': 'org.example.addon',
              'resources': <Object?>[
                <String, Object?>{'name': 'catalog', 'types': <String>['movie']},
                <String, Object?>{
                  'name': 'stream',
                  'types': <String>['movie'],
                  'idPrefixes': <String>['tt'],
                },
              ],
              'catalogs': <Object?>[
                <String, Object?>{'type': 'movie', 'id': 'popular'},
              ],
            });
          case '/addon/catalog/movie/popular.json':
            return _jsonResponse(200, <String, dynamic>{
              'metas': <Object?>[
                <String, Object?>{'id': 'tt12345', 'type': 'movie'},
              ],
            });
          case '/addon/stream/movie/tt12345.json':
            return _jsonResponse(200, <String, dynamic>{
              'streams': <Object?>[
                <String, Object?>{'url':'https://media.example.com/feature.m3u8','name':'1080p'},
              ],
            });
          case '/feature.m3u8':
            return _response(200,'#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=800000\nvariant/index.m3u8');
          case '/variant/index.m3u8':
            return _response(200,'#EXTM3U\n#EXTINF:4.0,\nsegment.ts\n#EXT-X-ENDLIST');
          case '/variant/segment.ts':
            return _rangeResponse();
          default:
            return _response(404, 'not found');
        }
      });
      final probe = _probeWithAdapter(adapter);

      try {
        final result = await probe.checkVideoSource(_stremioSource());

        expect(result.status, SourceHealthStatus.healthy);
        expect(result.reason, SourceHealthReason.streamsExtracted);
        expect(result.resultCount, 1);
        expect(result.extractedStreamCount, 1);
        expect(result.categoryEvidence['movies']?.status, SourceHealthStatus.healthy);
        expect(result.mediaTransportValidated, isTrue);
        expect(
          adapter.requests.map((request) => request.uri.path),
          <String>[
            '/addon/manifest.json','/addon/catalog/movie/popular.json',
            '/addon/stream/movie/tt12345.json','/feature.m3u8',
            '/variant/index.m3u8','/variant/segment.ts',
          ],
        );
        expect(adapter.requests.every((request) => request.method == 'GET'), isTrue);
      } finally {
        probe.dispose();
      }
    },
  );

  test(
    'Stremio health validation forwards bounded stream request headers',
    () async {
      final adapter = _FakeHttpAdapter((request) {
        switch (request.uri.path) {
          case '/addon/manifest.json':
            return _jsonResponse(200, _stremioManifest());
          case '/addon/catalog/movie/popular.json':
            return _jsonResponse(200, <String, dynamic>{
              'metas': <Object?>[
                <String, Object?>{'id': 'tt87001', 'type': 'movie'},
              ],
            });
          case '/addon/stream/movie/tt87001.json':
            return _jsonResponse(200, <String, dynamic>{
              'streams': <Object?>[
                <String, Object?>{
                  'url': 'https://media.example.com/protected.mp4',
                  'behaviorHints': <String, Object?>{
                    'proxyHeaders': <String, Object?>{
                      'request': <String, String>{
                        'Referer': 'https://upstream.example/watch',
                        'User-Agent': 'OpenStream Health Fixture',
                        'Authorization': 'Bearer stream-token',
                        'Cookie': 'session=stream-cookie',
                        'X-Source-Marker': 'from-proxy',
                        'Range': 'bytes=100-200',
                        'Host': 'spoofed.example',
                        'Connection': 'close',
                        'X-Bad-Value': 'bad\r\ninjected: yes',
                      },
                    },
                  },
                  'headers': <String, String>{
                    'Referer': 'https://player.example/title/87001',
                    'X-Source-Marker': 'from-explicit',
                  },
                },
              ],
            });
          case '/protected.mp4':
            return _rangeResponse();
          default:
            return _response(404, 'not found');
        }
      });
      final probe = _probeWithAdapter(adapter);

      try {
        final result = await probe.checkVideoSource(_stremioSource());
        final mediaRequest = adapter.requests.singleWhere(
          (request) => request.uri.path == '/protected.mp4',
        );
        final headers = <String, String>{
          for (final entry in mediaRequest.headers.entries)
            entry.key.toLowerCase(): entry.value.toString(),
        };

        expect(result.status, SourceHealthStatus.healthy);
        expect(headers['referer'], 'https://player.example/title/87001');
        expect(headers['user-agent'], 'OpenStream Health Fixture');
        expect(headers['authorization'], 'Bearer stream-token');
        expect(headers['cookie'], 'session=stream-cookie');
        expect(headers['x-source-marker'], 'from-explicit');
        expect(headers['range'], 'bytes=0-0');
        expect(headers.containsKey('host'), isFalse);
        expect(headers.containsKey('connection'), isFalse);
        expect(headers.containsKey('x-bad-value'), isFalse);
      } finally {
        probe.dispose();
      }
    },
  );

  test(
    'Stremio health validation preserves request headers for same-origin HLS segments',
    () async {
      final adapter = _FakeHttpAdapter((request) {
        switch (request.uri.path) {
          case '/addon/manifest.json':
            return _jsonResponse(200, _stremioManifest());
          case '/addon/catalog/movie/popular.json':
            return _jsonResponse(200, <String, dynamic>{
              'metas': <Object?>[
                <String, Object?>{'id': 'tt87002', 'type': 'movie'},
              ],
            });
          case '/addon/stream/movie/tt87002.json':
            return _jsonResponse(200, <String, dynamic>{
              'streams': <Object?>[
                <String, Object?>{
                  'url': 'https://media.example.com/master.m3u8',
                  'headers': <String, String>{
                    'Referer': 'https://player.example/',
                    'Authorization': 'Bearer hls-token',
                  },
                },
              ],
            });
          case '/master.m3u8':
            return _response(200, '#EXTM3U\n#EXTINF:5,\nsegment.ts\n');
          case '/segment.ts':
            return _rangeResponse();
          default:
            return _response(404, 'not found');
        }
      });
      final probe = _probeWithAdapter(adapter);

      try {
        final result = await probe.checkVideoSource(_stremioSource());
        final playlistRequest = adapter.requests.singleWhere(
          (request) => request.uri.path == '/master.m3u8',
        );
        final segmentRequest = adapter.requests.singleWhere(
          (request) => request.uri.path == '/segment.ts',
        );
        Map<String, String> normalizedHeaders(RequestOptions request) => {
          for (final entry in request.headers.entries)
            entry.key.toLowerCase(): entry.value.toString(),
        };

        expect(result.status, SourceHealthStatus.healthy);
        expect(normalizedHeaders(playlistRequest)['authorization'], 'Bearer hls-token');
        expect(normalizedHeaders(segmentRequest)['authorization'], 'Bearer hls-token');
        expect(normalizedHeaders(segmentRequest)['referer'], 'https://player.example/');
        expect(normalizedHeaders(segmentRequest)['range'], 'bytes=0-0');
      } finally {
        probe.dispose();
      }
    },
  );

  test(
    'Stremio health validation strips stream credentials on cross-origin redirects',
    () async {
      final adapter = _FakeHttpAdapter((request) {
        switch (request.uri.path) {
          case '/addon/manifest.json':
            return _jsonResponse(200, _stremioManifest());
          case '/addon/catalog/movie/popular.json':
            return _jsonResponse(200, <String, dynamic>{
              'metas': <Object?>[
                <String, Object?>{'id': 'tt87003', 'type': 'movie'},
              ],
            });
          case '/addon/stream/movie/tt87003.json':
            return _jsonResponse(200, <String, dynamic>{
              'streams': <Object?>[
                <String, Object?>{
                  'url': 'https://media.example.com/protected.mp4',
                  'headers': <String, String>{
                    'Authorization': 'Bearer do-not-leak',
                    'Cookie': 'session=do-not-leak',
                    'Referer': 'https://player.example/',
                    'User-Agent': 'OpenStream Health Fixture',
                    'X-Provider-Token': 'do-not-leak',
                  },
                },
              ],
            });
          case '/protected.mp4':
            return _response(
              302,
              '',
              headers: <String, List<String>>{
                'location': <String>['https://edge.example/final.mp4'],
              },
            );
          case '/final.mp4':
            return _rangeResponse();
          default:
            return _response(404, 'not found');
        }
      });
      final probe = _probeWithAdapter(adapter);

      try {
        final result = await probe.checkVideoSource(_stremioSource());
        final originalRequest = adapter.requests.singleWhere(
          (request) => request.uri.path == '/protected.mp4',
        );
        final redirectedRequest = adapter.requests.singleWhere(
          (request) => request.uri.path == '/final.mp4',
        );
        Map<String, String> normalizedHeaders(RequestOptions request) => {
          for (final entry in request.headers.entries)
            entry.key.toLowerCase(): entry.value.toString(),
        };
        final originalHeaders = normalizedHeaders(originalRequest);
        final redirectedHeaders = normalizedHeaders(redirectedRequest);

        expect(result.status, SourceHealthStatus.healthy);
        expect(originalHeaders['authorization'], 'Bearer do-not-leak');
        expect(originalHeaders['cookie'], 'session=do-not-leak');
        expect(originalHeaders['x-provider-token'], 'do-not-leak');
        expect(redirectedHeaders['authorization'], isNull);
        expect(redirectedHeaders['cookie'], isNull);
        expect(redirectedHeaders['referer'], isNull);
        expect(redirectedHeaders['user-agent'], isNull);
        expect(redirectedHeaders['x-provider-token'], isNull);
        expect(redirectedHeaders['range'], 'bytes=0-0');
      } finally {
        probe.dispose();
      }
    },
  );

  test(
    'Stremio validates a second direct URL from the same metadata response',
    () async {
      final adapter = _FakeHttpAdapter((request) {
        switch (request.uri.path) {
          case '/addon/manifest.json':
            return _jsonResponse(200, _stremioManifest());
          case '/addon/catalog/movie/popular.json':
            return _jsonResponse(200, <String, dynamic>{
              'metas': <Object?>[
                <String, Object?>{'id': 'tt91911', 'type': 'movie'},
              ],
            });
          case '/addon/stream/movie/tt91911.json':
            return _jsonResponse(200, <String, dynamic>{
              'streams': <Object?>[
                <String, Object?>{'url': 'https://media.example.com/broken.mp4'},
                <String, Object?>{'url': 'https://media.example.com/working.mp4'},
              ],
            });
          case '/broken.mp4':
            return _response(404, 'first stream unavailable');
          case '/working.mp4':
            return _rangeResponse();
          default:
            return _response(404, 'not found');
        }
      });
      final probe = _probeWithAdapter(adapter);

      try {
        final result = await probe.checkVideoSource(_stremioSource());

        expect(result.status, SourceHealthStatus.healthy);
        expect(result.mediaTransportValidated, isTrue);
        expect(result.extractedStreamCount, 1);
        expect(
          adapter.requests.map((request) => request.uri.path),
          <String>[
            '/addon/manifest.json',
            '/addon/catalog/movie/popular.json',
            '/addon/stream/movie/tt91911.json',
            '/broken.mp4',
            '/working.mp4',
          ],
        );
      } finally {
        probe.dispose();
      }
    },
  );

  test(
    'Stremio keeps the two-URL transport budget across metadata entries',
    () async {
      final adapter = _FakeHttpAdapter((request) {
        switch (request.uri.path) {
          case '/addon/manifest.json':
            return _jsonResponse(200, _stremioManifest());
          case '/addon/catalog/movie/popular.json':
            return _jsonResponse(200, <String, dynamic>{
              'metas': <Object?>[
                <String, Object?>{'id': 'tt91921', 'type': 'movie'},
                <String, Object?>{'id': 'tt91922', 'type': 'movie'},
              ],
            });
          case '/addon/stream/movie/tt91921.json':
            return _jsonResponse(200, <String, dynamic>{
              'streams': <Object?>[
                <String, Object?>{'url': 'https://media.example.com/one.mp4'},
                <String, Object?>{'url': 'https://media.example.com/two.mp4'},
              ],
            });
          case '/one.mp4':
          case '/two.mp4':
            return _response(404, 'sample unavailable');
          case '/addon/stream/movie/tt91922.json':
            return _jsonResponse(200, <String, dynamic>{
              'streams': <Object?>[
                <String, Object?>{'url': 'https://media.example.com/third.mp4'},
              ],
            });
          default:
            return _response(404, 'not found');
        }
      });
      final probe = _probeWithAdapter(adapter);

      try {
        final result = await probe.checkVideoSource(_stremioSource());

        expect(result.status, SourceHealthStatus.failed);
        expect(result.reason, SourceHealthReason.pathNotFound);
        expect(result.extractedStreamCount, 0);
        expect(
          adapter.requests.map((request) => request.uri.path),
          <String>[
            '/addon/manifest.json',
            '/addon/catalog/movie/popular.json',
            '/addon/stream/movie/tt91921.json',
            '/one.mp4',
            '/two.mp4',
          ],
        );
      } finally {
        probe.dispose();
      }
    },
  );

  test(
    'Stremio tries a second catalogue item when the first sample URL fails',
    () async {
      final adapter = _FakeHttpAdapter((request) {
        switch (request.uri.path) {
          case '/addon/manifest.json':
            return _jsonResponse(200, _stremioManifest());
          case '/addon/catalog/movie/popular.json':
            return _jsonResponse(200, <String, dynamic>{
              'metas': <Object?>[
                <String, Object?>{'id': 'tt11111', 'type': 'movie'},
                <String, Object?>{'id': 'tt22222', 'type': 'movie'},
              ],
            });
          case '/addon/stream/movie/tt11111.json':
            return _jsonResponse(200, <String, dynamic>{
              'streams': <Object?>[
                <String, Object?>{'url': 'https://media.example.com/broken.mp4'},
              ],
            });
          case '/addon/stream/movie/tt22222.json':
            return _jsonResponse(200, <String, dynamic>{
              'streams': <Object?>[
                <String, Object?>{'url': 'https://media.example.com/working.mp4'},
              ],
            });
          case '/broken.mp4':
            return _response(404, 'sample item unavailable');
          case '/working.mp4':
            return _rangeResponse();
          default:
            return _response(404, 'not found');
        }
      });
      final probe = _probeWithAdapter(adapter);

      try {
        final result = await probe.checkVideoSource(_stremioSource());

        expect(result.status, SourceHealthStatus.healthy);
        expect(result.mediaTransportValidated, isTrue);
        expect(result.extractedStreamCount, 1);
        expect(
          adapter.requests.map((request) => request.uri.path).where(
            (path) => path.startsWith('/addon/stream/'),
          ),
          <String>[
            '/addon/stream/movie/tt11111.json',
            '/addon/stream/movie/tt22222.json',
          ],
        );
      } finally {
        probe.dispose();
      }
    },
  );

  test(
    'Stremio tries one alternate catalogue when the default catalogue is empty',
    () async {
      final adapter = _FakeHttpAdapter((request) {
        switch (request.uri.path) {
          case '/addon/manifest.json':
            return _jsonResponse(200, <String, dynamic>{
              'id': 'org.example.catalog-fallback',
              'resources': <Object?>[
                <String, Object?>{'name': 'catalog', 'types': <String>['movie']},
                <String, Object?>{'name': 'stream', 'types': <String>['movie']},
              ],
              'catalogs': <Object?>[
                <String, Object?>{'type': 'movie', 'id': 'popular'},
                <String, Object?>{'type': 'movie', 'id': 'recent'},
                <String, Object?>{'type': 'movie', 'id': 'archive'},
              ],
            });
          case '/addon/catalog/movie/popular.json':
            return _jsonResponse(200, <String, dynamic>{'metas': <Object?>[]});
          case '/addon/catalog/movie/recent.json':
            return _jsonResponse(200, <String, dynamic>{
              'metas': <Object?>[
                <String, Object?>{'id': 'tt98765', 'type': 'movie'},
              ],
            });
          case '/addon/stream/movie/tt98765.json':
            return _jsonResponse(200, <String, dynamic>{
              'streams': <Object?>[
                <String, Object?>{'url': 'https://media.example.com/recent.mp4'},
              ],
            });
          case '/recent.mp4':
            return _rangeResponse();
          default:
            return _response(404, 'not found');
        }
      });
      final probe = _probeWithAdapter(adapter);

      try {
        final result = await probe.checkVideoSource(_stremioSource());

        expect(result.status, SourceHealthStatus.healthy);
        expect(result.reason, SourceHealthReason.streamsExtracted);
        expect(result.resultCount, 1);
        expect(result.extractedStreamCount, 1);
        expect(result.categoryEvidence['movies']?.mediaTransportValidated, isTrue);
        expect(
          adapter.requests.map((request) => request.uri.path),
          <String>[
            '/addon/manifest.json',
            '/addon/catalog/movie/popular.json',
            '/addon/catalog/movie/recent.json',
            '/addon/stream/movie/tt98765.json',
            '/recent.mp4',
          ],
        );
        expect(
          adapter.requests.any(
            (request) => request.uri.path == '/addon/catalog/movie/archive.json',
          ),
          isFalse,
        );
      } finally {
        probe.dispose();
      }
    },
  );

  test(
    'Stremio does not use a same-category fallback after an authorization barrier',
    () async {
      final adapter = _FakeHttpAdapter((request) {
        switch (request.uri.path) {
          case '/addon/manifest.json':
            return _jsonResponse(200, <String, dynamic>{
              'id': 'org.example.catalog-auth-barrier',
              'resources': <Object?>[
                <String, Object?>{'name': 'catalog', 'types': <String>['movie']},
                <String, Object?>{'name': 'stream', 'types': <String>['movie']},
              ],
              'catalogs': <Object?>[
                <String, Object?>{'type': 'movie', 'id': 'popular'},
                <String, Object?>{'type': 'movie', 'id': 'recent'},
              ],
            });
          case '/addon/catalog/movie/popular.json':
            return _response(401, 'unauthorized');
          default:
            return _response(404, 'not found');
        }
      });
      final probe = _probeWithAdapter(adapter);

      try {
        final result = await probe.checkVideoSource(_stremioSource());

        expect(result.status, SourceHealthStatus.needsConfiguration);
        expect(result.reason, SourceHealthReason.unauthorized);
        expect(result.httpStatusCode, 401);
        expect(result.categoryEvidence['movies']?.status, SourceHealthStatus.needsConfiguration);
        expect(
          adapter.requests.map((request) => request.uri.path),
          <String>[
            '/addon/manifest.json',
            '/addon/catalog/movie/popular.json',
          ],
        );
      } finally {
        probe.dispose();
      }
    },
  );

  test(
    'Stremio checks movie and series catalogues independently',
    () async {
      final adapter = _FakeHttpAdapter((request) {
        switch (request.uri.path) {
          case '/addon/manifest.json':
            return _jsonResponse(200, <String, dynamic>{
              'id': 'org.example.multi-category',
              'resources': <Object?>[
                <String, Object?>{
                  'name': 'catalog',
                  'types': <String>['movie', 'series'],
                },
                <String, Object?>{
                  'name': 'stream',
                  'types': <String>['movie', 'series'],
                },
              ],
              'catalogs': <Object?>[
                <String, Object?>{'type': 'movie', 'id': 'popular'},
                <String, Object?>{'type': 'series', 'id': 'recent'},
              ],
            });
          case '/addon/catalog/movie/popular.json':
            return _jsonResponse(200, <String, dynamic>{
              'metas': <Object?>[
                <String, Object?>{'id': 'tt12345', 'type': 'movie'},
              ],
            });
          case '/addon/catalog/series/recent.json':
            return _jsonResponse(200, <String, dynamic>{
              'metas': <Object?>[
                <String, Object?>{'id': 'show-123', 'type': 'series'},
              ],
            });
          case '/addon/stream/movie/tt12345.json':
            return _jsonResponse(200, <String, dynamic>{
              'streams': <Object?>[
                <String, Object?>{
                  'url': 'https://media.example.com/movie.mp4',
                },
              ],
            });
          case '/addon/stream/series/show-123.json':
            return _jsonResponse(200, <String, dynamic>{
              'streams': <Object?>[
                <String, Object?>{
                  'url': 'https://media.example.com/series.mp4',
                },
              ],
            });
          case '/movie.mp4':
          case '/series.mp4':
            return _rangeResponse();
          default:
            return _response(404, 'not found');
        }
      });
      final probe = _probeWithAdapter(adapter);

      try {
        final result = await probe.checkVideoSource(_stremioSource());

        expect(result.status, SourceHealthStatus.healthy);
        expect(result.reason, SourceHealthReason.streamsExtracted);
        expect(result.resultCount, 2);
        expect(result.extractedStreamCount, 2);
        expect(result.mediaTransportValidated, isTrue);
        expect(result.categoryEvidence.keys, <String>['movies', 'series']);
        expect(result.categoryEvidence['movies']?.streamCount, 1);
        expect(result.categoryEvidence['series']?.streamCount, 1);
        expect(
          adapter.requests.map((request) => request.uri.path),
          containsAll(<String>[
            '/addon/catalog/movie/popular.json',
            '/addon/catalog/series/recent.json',
            '/addon/stream/movie/tt12345.json',
            '/addon/stream/series/show-123.json',
          ]),
        );
      } finally {
        probe.dispose();
      }
    },
  );

  test(
    'Stremio mixed movie and series outcomes remain independent and aggregate to Partial',
    () async {
      final adapter = _FakeHttpAdapter((request) {
        switch (request.uri.path) {
          case '/addon/manifest.json':
            return _jsonResponse(200, <String, dynamic>{
              'id': 'org.example.mixed-category',
              'resources': <Object?>[
                <String, Object?>{
                  'name': 'catalog',
                  'types': <String>['movie', 'series'],
                },
                <String, Object?>{
                  'name': 'stream',
                  'types': <String>['movie', 'series'],
                },
              ],
              'catalogs': <Object?>[
                <String, Object?>{'type': 'movie', 'id': 'popular'},
                <String, Object?>{'type': 'series', 'id': 'recent'},
              ],
            });
          case '/addon/catalog/movie/popular.json':
            return _jsonResponse(200, <String, dynamic>{
              'metas': <Object?>[
                <String, Object?>{'id': 'tt12345', 'type': 'movie'},
              ],
            });
          case '/addon/catalog/series/recent.json':
            return _jsonResponse(200, <String, dynamic>{
              'metas': <Object?>[],
            });
          case '/addon/stream/movie/tt12345.json':
            return _jsonResponse(200, <String, dynamic>{
              'streams': <Object?>[
                <String, Object?>{
                  'url': 'https://media.example.com/movie.mp4',
                },
              ],
            });
          case '/movie.mp4':
            return _rangeResponse();
          default:
            return _response(404, 'not found');
        }
      });
      final probe = _probeWithAdapter(adapter);

      try {
        final result = await probe.checkVideoSource(_stremioSource());

        expect(result.status, SourceHealthStatus.partial);
        expect(result.reason, SourceHealthReason.partialCategoryFailure);
        expect(result.resultCount, 1);
        expect(result.extractedStreamCount, 1);
        expect(result.mediaTransportValidated, isTrue);
        expect(result.categoryEvidence.keys, <String>['movies', 'series']);
        expect(
          result.categoryEvidence['movies']?.status,
          SourceHealthStatus.healthy,
        );
        expect(
          result.categoryEvidence['series']?.status,
          SourceHealthStatus.reachable,
        );
        expect(
          result.categoryEvidence['series']?.reason,
          SourceHealthReason.emptySearchResults,
        );
      } finally {
        probe.dispose();
      }
    },
  );

  test(
    'Stremio prioritizes Movies, Series and Anime over earlier secondary catalogues',
    () async {
      final adapter = _FakeHttpAdapter((request) {
        if (request.uri.path == '/addon/manifest.json') {
          return _jsonResponse(200, <String, dynamic>{
            'id': 'org.example.category-priority',
            'resources': <Object?>[
              <String, Object?>{
                'name': 'catalog',
                'types': <String>[
                  'documentary',
                  'sports',
                  'movie',
                  'series',
                  'anime',
                ],
              },
              <String, Object?>{
                'name': 'stream',
                'types': <String>[
                  'documentary',
                  'sports',
                  'movie',
                  'series',
                  'anime',
                ],
              },
            ],
            // Secondary types intentionally precede all three core lanes.
            'catalogs': <Object?>[
              <String, Object?>{'type': 'documentary', 'id': 'archive'},
              <String, Object?>{'type': 'sports', 'id': 'live'},
              <String, Object?>{'type': 'movie', 'id': 'popular'},
              <String, Object?>{'type': 'series', 'id': 'recent'},
              <String, Object?>{'type': 'anime', 'id': 'seasonal'},
            ],
          });
        }
        if (request.uri.path.startsWith('/addon/catalog/')) {
          return _jsonResponse(200, <String, dynamic>{'metas': <Object?>[]});
        }
        return _response(404, 'not found');
      });
      final probe = _probeWithAdapter(adapter);

      try {
        final result = await probe.checkVideoSource(_stremioSource());
        final catalogueRequests = adapter.requests
            .map((request) => request.uri.path)
            .where((path) => path.startsWith('/addon/catalog/'))
            .toList(growable: false);

        expect(result.status, SourceHealthStatus.reachable);
        expect(result.categoryEvidence.keys, <String>[
          'movies',
          'series',
          'anime',
        ]);
        expect(catalogueRequests, <String>[
          '/addon/catalog/movie/popular.json',
          '/addon/catalog/series/recent.json',
          '/addon/catalog/anime/seasonal.json',
        ]);
        expect(
          catalogueRequests,
          isNot(contains('/addon/catalog/documentary/archive.json')),
        );
        expect(
          catalogueRequests,
          isNot(contains('/addon/catalog/sports/live.json')),
        );
      } finally {
        probe.dispose();
      }
    },
  );

  test(
    'Stremio deduplicates catalogues by category and applies the three-category cap',
    () async {
      final adapter = _FakeHttpAdapter((request) {
        if (request.uri.path == '/addon/manifest.json') {
          return _jsonResponse(200, <String, dynamic>{
            'id': 'org.example.catalog-budget',
            'resources': <Object?>[
              <String, Object?>{
                'name': 'catalog',
                'types': <String>['movie', 'series', 'anime', 'documentary'],
              },
              <String, Object?>{
                'name': 'stream',
                'types': <String>['movie', 'series', 'anime', 'documentary'],
              },
            ],
            'catalogs': <Object?>[
              <String, Object?>{
                'type': 'movie',
                'id': 'requires-extra',
                'extra': <Object?>[
                  <String, Object?>{'name': 'genre', 'isRequired': true},
                ],
              },
              <String, Object?>{'type': 'movie', 'id': 'popular'},
              <String, Object?>{'type': 'movie', 'id': 'popular-secondary'},
              <String, Object?>{'type': 'movie', 'id': 'popular-tertiary'},
              <String, Object?>{'type': 'series', 'id': 'recent'},
              <String, Object?>{'type': 'anime', 'id': 'seasonal'},
              <String, Object?>{'type': 'documentary', 'id': 'archive'},
            ],
          });
        }
        if (request.uri.path.startsWith('/addon/catalog/')) {
          return _jsonResponse(200, <String, dynamic>{'metas': <Object?>[]});
        }
        return _response(404, 'not found');
      });
      final probe = _probeWithAdapter(adapter);

      try {
        final result = await probe.checkVideoSource(_stremioSource());
        final requestedPaths = adapter.requests
            .map((request) => request.uri.path)
            .toList(growable: false);

        expect(result.status, SourceHealthStatus.reachable);
        expect(result.categoryEvidence.keys, <String>[
          'movies',
          'series',
          'anime',
        ]);
        expect(
          requestedPaths,
          containsAll(<String>[
            '/addon/catalog/movie/popular.json',
            '/addon/catalog/movie/popular-secondary.json',
            '/addon/catalog/series/recent.json',
            '/addon/catalog/anime/seasonal.json',
          ]),
        );
        expect(
          requestedPaths,
          isNot(contains('/addon/catalog/movie/requires-extra.json')),
        );
        expect(
          requestedPaths,
          isNot(contains('/addon/catalog/movie/popular-tertiary.json')),
        );
        expect(
          requestedPaths,
          isNot(contains('/addon/catalog/documentary/archive.json')),
        );
      } finally {
        probe.dispose();
      }
    },
  );

  test('Stremio configuration redirect is reported as setup required', () async {
    final adapter = _FakeHttpAdapter((request) {
      if (request.uri.path == '/addon/manifest.json') {
        return _response(
          302,
          '',
          headers: <String, List<String>>{
            'location': <String>['/addon/configure'],
          },
        );
      }
      if (request.uri.path == '/addon/configure') {
        return _response(
          200,
          '<html>Configure add-on</html>',
          headers: <String, List<String>>{
            Headers.contentTypeHeader: <String>['text/html; charset=utf-8'],
          },
        );
      }
      return _response(404, 'not found');
    });
    final probe = _probeWithAdapter(adapter);

    try {
      final result = await probe.checkVideoSource(_stremioSource());

      expect(result.status, SourceHealthStatus.needsConfiguration);
      expect(result.reason, SourceHealthReason.configurationRequired);
      expect(adapter.requests.map((request) => request.uri.path), <String>[
        '/addon/manifest.json',
        '/addon/configure',
      ]);
    } finally {
      probe.dispose();
    }
  });

  test('Stremio configuration requirement stops before network access', () async {
    final adapter = _FakeHttpAdapter((request) => _response(200, 'unexpected'));
    final probe = _probeWithAdapter(adapter);
    const source = SourceManifest(
      id: 'configured-addon',
      name: 'Configured Add-on',
      engine: SourceEngineDescriptor(
        rawType: 'stremio',
        kind: SourceEngineKind.stremio,
        endpoint: 'https://addon.example.com/manifest.json',
        config: <String, dynamic>{'configurationRequired': true},
      ),
    );

    try {
      final result = await probe.checkVideoSource(source);

      expect(result.status, SourceHealthStatus.needsConfiguration);
      expect(result.reason, SourceHealthReason.configurationRequired);
      expect(adapter.requests, isEmpty);
    } finally {
      probe.dispose();
    }
  });

  test('Stremio empty catalogue is reachable, not healthy', () async {
    final adapter = _FakeHttpAdapter((request) {
      if (request.uri.path.endsWith('/manifest.json')) {
        return _jsonResponse(200, _stremioManifest());
      }
      return _jsonResponse(200, <String, dynamic>{'metas': <Object?>[]});
    });
    final probe = _probeWithAdapter(adapter);

    try {
      final result = await probe.checkVideoSource(_stremioSource());

      expect(result.status, SourceHealthStatus.reachable);
      expect(result.reason, SourceHealthReason.emptySearchResults);
      expect(result.resultCount, 0);
      expect(result.categoryEvidence['movies']?.reason, SourceHealthReason.emptySearchResults);
      expect(adapter.requests, hasLength(2));
    } finally {
      probe.dispose();
    }
  });

  test('Stremio does not probe a stream resource with a mismatched ID prefix', () async {
    final adapter = _FakeHttpAdapter((request) {
      if (request.uri.path.endsWith('/manifest.json')) {
        return _jsonResponse(200, _stremioManifest(idPrefixes: <String>['tmdb:']));
      }
      return _jsonResponse(200, <String, dynamic>{
        'metas': <Object?>[
          <String, Object?>{'id': 'tt12345', 'type': 'movie'},
        ],
      });
    });
    final probe = _probeWithAdapter(adapter);

    try {
      final result = await probe.checkVideoSource(_stremioSource());

      expect(result.status, SourceHealthStatus.reachable);
      expect(result.reason, SourceHealthReason.endpointResponded);
      expect(result.resultCount, 1);
      expect(adapter.requests, hasLength(2));
      expect(
        adapter.requests.any((request) => request.uri.path.contains('/stream/')),
        isFalse,
      );
    } finally {
      probe.dispose();
    }
  });

  test('Stremio string stream resources honor root ID prefixes', () async {
    final adapter = _FakeHttpAdapter((request) {
      if (request.uri.path.endsWith('/manifest.json')) {
        return _jsonResponse(200, <String, dynamic>{
          'id': 'org.example.root-prefix',
          'types': <String>['movie'],
          'idPrefixes': <String>['tmdb:'],
          'resources': <String>['catalog', 'stream'],
          'catalogs': <Object?>[
            <String, Object?>{'type': 'movie', 'id': 'popular'},
          ],
        });
      }
      if (request.uri.path.endsWith('/catalog/movie/popular.json')) {
        return _jsonResponse(200, <String, dynamic>{
          'metas': <Object?>[
            <String, Object?>{'id': 'tt12345', 'type': 'movie'},
          ],
        });
      }
      return _response(404, 'not found');
    });
    final probe = _probeWithAdapter(adapter);

    try {
      final result = await probe.checkVideoSource(_stremioSource());

      expect(result.status, SourceHealthStatus.reachable);
      expect(result.reason, SourceHealthReason.endpointResponded);
      expect(adapter.requests, hasLength(2));
      expect(
        adapter.requests.any((request) => request.uri.path.contains('/stream/')),
        isFalse,
      );
    } finally {
      probe.dispose();
    }
  });

  test('Stremio torrent and external entries are not counted as direct streams', () async {
    final adapter = _stremioAdapter(
      streamBody: <String, dynamic>{
        'streams': <Object?>[
          <String, Object?>{'infoHash': '0123456789abcdef'},
          <String, Object?>{'externalUrl': 'https://youtube.com/watch?v=sample'},
          <String, Object?>{'url': 'magnet:?xt=urn:btih:0123456789abcdef'},
        ],
      },
    );
    final probe = _probeWithAdapter(adapter);

    try {
      final result = await probe.checkVideoSource(_stremioSource());

      expect(result.status, SourceHealthStatus.partial);
      expect(result.reason, SourceHealthReason.streamExtractionFailed);
      expect(result.extractedStreamCount, 0);
      expect(result.categoryEvidence['movies']?.streamCount, 0);
    } finally {
      probe.dispose();
    }
  });

  test('Stremio preserves rate-limit evidence from the stream resource', () async {
    final adapter = _stremioAdapter(
      streamStatus: 429,
      streamBodyText: 'rate limited',
    );
    final probe = _probeWithAdapter(adapter);

    try {
      final result = await probe.checkVideoSource(_stremioSource());

      expect(result.status, SourceHealthStatus.temporarilyBlocked);
      expect(result.reason, SourceHealthReason.rateLimited);
      expect(result.httpStatusCode, 429);
      expect(
        result.categoryEvidence['movies']?.status,
        SourceHealthStatus.temporarilyBlocked,
      );
      expect(result.categoryEvidence['movies']?.httpStatusCode, 429);
    } finally {
      probe.dispose();
    }
  });

  test('VidKing 422 without a media ID is reachable, not stream healthy', () async {
    final adapter = _FakeHttpAdapter(
      (_) => _response(422, 'mediaId is required'),
    );
    final probe = _probeWithAdapter(adapter);
    const source = SourceManifest(
      id: 'vidking-source',
      name: 'VidKing Direct',
      engine: SourceEngineDescriptor(
        rawType: 'vidking-direct',
        kind: SourceEngineKind.vidkingDirect,
        endpoint: 'api/source',
      ),
    );

    try {
      final result = await probe.checkVideoSource(source);

      expect(result.status, SourceHealthStatus.reachable);
      expect(result.reason, SourceHealthReason.apiRequiresMedia);
      expect(result.httpStatusCode, 422);
      expect(adapter.requests.single.uri.host, 'api.speedracelight.com');
      expect(adapter.requests.single.uri.path, '/seed');
    } finally {
      probe.dispose();
    }
  });

  test('VidKing WebView checks the VidKing site origin only', () async {
    final adapter = _FakeHttpAdapter((request) => _response(200, ''));
    final probe = _probeWithAdapter(adapter);
    const source = SourceManifest(
      id: 'vidking-webview',
      name: 'VidKing WebView',
      engine: SourceEngineDescriptor(
        rawType: 'vidking-webview',
        kind: SourceEngineKind.vidkingWebView,
      ),
    );

    try {
      final result = await probe.checkVideoSource(source);

      expect(result.status, SourceHealthStatus.reachable);
      expect(result.reason, SourceHealthReason.endpointResponded);
      expect(adapter.requests.single.method, 'HEAD');
      expect(adapter.requests.single.uri.origin, 'https://www.vidking.net');
      expect(adapter.requests.single.uri.path, '/');
    } finally {
      probe.dispose();
    }
  });

  test('Web Embed falls back from HEAD only when the origin rejects HEAD', () async {
    final adapter = _FakeHttpAdapter((request) {
      if (request.method == 'HEAD') return _response(405, '');
      return _response(200, '<html>player</html>');
    });
    final probe = _probeWithAdapter(adapter);
    const source = SourceManifest(
      id: 'web-embed',
      name: 'Web Embed',
      homepage: 'https://embed.example.com/watch/title/123',
      engine: SourceEngineDescriptor(
        rawType: 'web-embed',
        kind: SourceEngineKind.webEmbed,
      ),
    );

    try {
      final result = await probe.checkVideoSource(source);

      expect(result.status, SourceHealthStatus.reachable);
      expect(result.reason, SourceHealthReason.endpointResponded);
      expect(adapter.requests.map((request) => request.method), <String>['HEAD', 'GET']);
      expect(
          adapter.requests.every(
            (request) => !request.uri.path.contains('/watch/'),
          ),
          isTrue,
        );
    } finally {
      probe.dispose();
    }
  });

  test('endpoint probes do not fall back to GET after a real HEAD error', () async {
    final adapter = _FakeHttpAdapter((request) {
      if (request.method == 'HEAD') return _response(404, '');
      return _response(200, '<html>unexpected fallback</html>');
    });
    final probe = _probeWithAdapter(adapter);
    const source = SourceManifest(
      id: 'web-embed-404',
      name: 'Web Embed 404',
      homepage: 'https://embed.example.com/watch/title/404',
      engine: SourceEngineDescriptor(
        rawType: 'web-embed',
        kind: SourceEngineKind.webEmbed,
      ),
    );

    try {
      final result = await probe.checkVideoSource(source);

      expect(result.status, SourceHealthStatus.failed);
      expect(result.reason, SourceHealthReason.pathNotFound);
      expect(adapter.requests.map((request) => request.method), <String>['HEAD']);
    } finally {
      probe.dispose();
    }
  });


  test('DASH manifest validates one representation initialization resource', () async {
    final adapter=_FakeHttpAdapter((request) {
      if(request.uri.path=='/manifest.mpd') return _response(200,
        r'<MPD><Period><AdaptationSet><Representation id="v1" bandwidth="200"><BaseURL>video/</BaseURL><SegmentTemplate initialization="init-$RepresentationID$.mp4"/></Representation></AdaptationSet></Period></MPD>');
      if(request.uri.path=='/video/init-v1.mp4') return _rangeResponse();
      return _response(404,'not found');
    });
    final runtime=_SingleStreamQuickJsProviderRuntime(streamUrl:'https://media.example.com/manifest.mpd',container:'mpd');
    final probe=_probeWithAdapter(adapter,runtime:runtime);
    const source=SourceManifest(id:'dash',name:'DASH',tags:<String>['movies'],
      engine:SourceEngineDescriptor(rawType:'javascript',kind:SourceEngineKind.javascript,endpoint:'https://example.com/provider.js'));
    try {
      final result=await probe.checkVideoSource(source);
      expect(result.status,SourceHealthStatus.healthy);
      expect(result.mediaTransportValidated,isTrue);
      expect(adapter.requests.map((r)=>r.uri.path),<String>['/manifest.mpd','/video/init-v1.mp4']);
    } finally { probe.dispose(); }
  });

  test('progressive media that ignores Range remains Partial',() async {
    final adapter=_FakeHttpAdapter((request)=>_response(200,'Range ignored'));
    final runtime=_SingleStreamQuickJsProviderRuntime(streamUrl:'https://media.example.com/movie.mp4',container:'mp4');
    final probe=_probeWithAdapter(adapter,runtime:runtime);
    const source=SourceManifest(id:'range',name:'Range',tags:<String>['movies'],
      engine:SourceEngineDescriptor(rawType:'javascript',kind:SourceEngineKind.javascript,endpoint:'https://example.com/provider.js'));
    try {
      final result=await probe.checkVideoSource(source);
      expect(result.status,SourceHealthStatus.partial);
      expect(result.extractedStreamCount,0);
      expect(adapter.requests.single.headers.entries.any((h)=>h.key.toLowerCase()=='range'),isTrue);
    } finally { probe.dispose(); }
  });

  test('old extraction-only Healthy sessions downgrade to Partial',() {
    const source=SourceManifest(id:'old',name:'Old',tags:<String>['movies'],
      engine:SourceEngineDescriptor(rawType:'javascript',kind:SourceEngineKind.javascript,endpoint:'https://example.com/provider.js'));
    final restored=SourceHealthCheckResult.fromJson(_healthyResult(source).toJson());
    final category=SourceHealthCategoryEvidence.fromJson(<String,dynamic>{
      'category':'movies','resultCount':1,'streamCount':1,'elapsedMs':3,
      'status':'healthy','reason':'streamsExtracted',
    });
    expect(restored.status,SourceHealthStatus.partial);
    expect(restored.mediaTransportValidated,isFalse);
    expect(category.status,SourceHealthStatus.partial);
  });


  test('Mihon Healthy sessions are not downgraded by video transport migration', () {
    final restored = SourceHealthCheckResult.fromJson(<String, dynamic>{
      'id': '42',
      'name': 'Example Manga',
      'engineLabel': 'Mihon',
      'status': 'healthy',
      'reason': 'endpointResponded',
      'elapsedMs': 12,
      'mihonSource': <String, dynamic>{
        'id': 42,
        'name': 'Example Manga',
        'lang': 'en',
        'pkg': 'org.example.mihon',
        'baseUrl': 'https://example.com',
        'version': '1.0',
        'nsfw': false,
      },
    });
    expect(restored.status, SourceHealthStatus.healthy);
    expect(restored.mihonSource?.id, 42);
    expect(restored.mediaTransportValidated, isFalse);
  });


  test('HTTPS HLS playlists cannot downgrade child requests to HTTP', () async {
    final adapter = _FakeHttpAdapter((request) {
      if (request.uri.path == '/master.m3u8') {
        return _response(
          200,
          '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=500000\nhttp://media.example.com/variant.m3u8',
        );
      }
      return _response(200, '#EXTM3U\n#EXTINF:4.0,\nsegment.ts');
    });
    final runtime = _SingleStreamQuickJsProviderRuntime(
      streamUrl: 'https://media.example.com/master.m3u8',
      container: 'hls',
    );
    final probe = _probeWithAdapter(adapter, runtime: runtime);
    const source = SourceManifest(
      id: 'https-downgrade',
      name: 'HTTPS downgrade',
      tags: <String>['movies'],
      engine: SourceEngineDescriptor(
        rawType: 'javascript',
        kind: SourceEngineKind.javascript,
        endpoint: 'https://example.com/provider.js',
      ),
    );
    try {
      final result = await probe.checkVideoSource(source);
      expect(result.status, SourceHealthStatus.partial);
      expect(
        adapter.requests.map((request) => request.uri.toString()),
        <String>['https://media.example.com/master.m3u8'],
      );
    } finally {
      probe.dispose();
    }
  });

  test('DASH HTTPS MPD rejects an HTTP BaseURL without requesting it', () async {
    final adapter = _FakeHttpAdapter((request) {
      if (request.uri.path == '/manifest.mpd') {
        return _response(
          200,
          '<MPD><BaseURL>http://media.example.com/video/</BaseURL>'
          '<Period><AdaptationSet><Representation>'
          '<SegmentTemplate initialization="init.mp4"/>'
          '</Representation></AdaptationSet></Period></MPD>',
        );
      }
      return _rangeResponse();
    });
    final runtime = _SingleStreamQuickJsProviderRuntime(
      streamUrl: 'https://media.example.com/manifest.mpd',
      container: 'mpd',
    );
    final probe = _probeWithAdapter(adapter, runtime: runtime);
    const source = SourceManifest(
      id: 'dash-https-downgrade',
      name: 'DASH HTTPS downgrade',
      tags: <String>['movies'],
      engine: SourceEngineDescriptor(
        rawType: 'javascript',
        kind: SourceEngineKind.javascript,
        endpoint: 'https://example.com/provider.js',
      ),
    );
    try {
      final result = await probe.checkVideoSource(source);
      expect(result.status, SourceHealthStatus.partial);
      expect(
        adapter.requests.map((request) => request.uri.toString()),
        <String>['https://media.example.com/manifest.mpd'],
      );
    } finally {
      probe.dispose();
    }
  });


  test('shares global and per-host request budgets across source probes', () async {
    Future<int> runBatch({
      required int perHostLimit,
      required int globalLimit,
      required int expectedMaximum,
      required List<SourceManifest> sources,
    }) async {
      var active = 0;
      var maximumActive = 0;
      final release = Completer<void>();
      final reachedLimit = Completer<void>();
      final expectedLimit = expectedMaximum;
      final adapter = _FakeHttpAdapter((request) async {
        active++;
        if (active > maximumActive) maximumActive = active;
        if (!reachedLimit.isCompleted && active >= expectedLimit) {
          reachedLimit.complete();
        }
        await release.future;
        active--;
        return _response(200, '');
      });
      final probe = _probeWithAdapter(
        adapter,
        limits: SourceHealthProbeLimits(
          maxConcurrentSources: sources.length,
          maxConcurrentRequests: globalLimit,
          maxConcurrentRequestsPerHost: perHostLimit,
        ),
      );
      try {
        final pending = probe.checkVideoSources(sources);
        await reachedLimit.future.timeout(const Duration(seconds: 1));
        expect(maximumActive, lessThanOrEqualTo(expectedLimit));
        release.complete();
        await pending;
        return maximumActive;
      } finally {
        if (!release.isCompleted) release.complete();
        probe.dispose();
      }
    }

    final sharedHost = List<SourceManifest>.generate(
      6,
      (index) => SourceManifest(
        id: 'shared-$index',
        name: 'Shared $index',
        homepage: 'https://shared.example.com/',
        engine: const SourceEngineDescriptor(
          rawType: 'web-embed',
          kind: SourceEngineKind.webEmbed,
        ),
      ),
    );
    expect(
      await runBatch(
        perHostLimit: 2,
        globalLimit: 4,
        expectedMaximum: 2,
        sources: sharedHost,
      ),
      2,
    );

    final distinctHosts = List<SourceManifest>.generate(
      6,
      (index) => SourceManifest(
        id: 'distinct-$index',
        name: 'Distinct $index',
        homepage: 'https://host-$index.example.com/',
        engine: const SourceEngineDescriptor(
          rawType: 'web-embed',
          kind: SourceEngineKind.webEmbed,
        ),
      ),
    );
    expect(
      await runBatch(
        perHostLimit: 2,
        globalLimit: 3,
        expectedMaximum: 3,
        sources: distinctHosts,
      ),
      3,
    );
  });

  test('retries one transient HTTP response and honors Retry-After zero', () async {
    var requests = 0;
    final adapter = _FakeHttpAdapter((request) {
      requests++;
      if (requests == 1) {
        return _response(
          503,
          'temporarily unavailable',
          headers: <String, List<String>>{
            'retry-after': <String>['0'],
          },
        );
      }
      return _response(200, '');
    });
    final probe = _probeWithAdapter(adapter);
    const source = SourceManifest(
      id: 'retry-after-zero',
      name: 'Retry after zero',
      homepage: 'https://retry.example.com/',
      engine: SourceEngineDescriptor(
        rawType: 'web-embed',
        kind: SourceEngineKind.webEmbed,
      ),
    );
    try {
      final result = await probe.checkVideoSource(source);
      expect(result.status, SourceHealthStatus.reachable);
      expect(requests, 2);
    } finally {
      probe.dispose();
    }
  });

  test('does not retry early when Retry-After exceeds the configured cap', () async {
    var requests = 0;
    final adapter = _FakeHttpAdapter((request) {
      requests++;
      return _response(
        503,
        'temporarily unavailable',
        headers: <String, List<String>>{
          'retry-after': <String>['10'],
        },
      );
    });
    final probe = _probeWithAdapter(
      adapter,
      limits: const SourceHealthProbeLimits(
        maxRetryAfterDelay: Duration(seconds: 1),
      ),
    );
    const source = SourceManifest(
      id: 'retry-after-cap',
      name: 'Retry after cap',
      homepage: 'https://retry-cap.example.com/',
      engine: SourceEngineDescriptor(
        rawType: 'web-embed',
        kind: SourceEngineKind.webEmbed,
      ),
    );
    try {
      final result = await probe.checkVideoSource(source);
      expect(result.status, SourceHealthStatus.failed);
      expect(requests, 1);
    } finally {
      probe.dispose();
    }
  });

  test('per-source deadline cancels the active HTTP request', () async {
    final entered = Completer<void>();
    final adapter = _FakeHttpAdapter((request) async {
      if (!entered.isCompleted) entered.complete();
      await Completer<void>().future;
      return _response(200, '');
    });
    final probe = _probeWithAdapter(
      adapter,
      limits: const SourceHealthProbeLimits(
        perSourceDeadline: Duration(milliseconds: 30),
      ),
    );
    const source = SourceManifest(
      id: 'deadline-source',
      name: 'Deadline source',
      homepage: 'https://deadline.example.com/',
      engine: SourceEngineDescriptor(
        rawType: 'web-embed',
        kind: SourceEngineKind.webEmbed,
      ),
    );
    try {
      final pending = probe.checkVideoSource(source);
      await entered.future.timeout(const Duration(seconds: 1));
      final result = await pending;
      expect(result.status, SourceHealthStatus.failed);
      expect(result.reason, SourceHealthReason.timeout);
      expect(adapter.requests, hasLength(1));
    } finally {
      probe.dispose();
    }
  });

  test('batch cancellation reaches active requests and marks queued sources Not tested', () async {
    final entered = Completer<void>();
    final adapter = _FakeHttpAdapter((request) async {
      if (!entered.isCompleted) entered.complete();
      await Completer<void>().future;
      return _response(200, '');
    });
    final probe = _probeWithAdapter(
      adapter,
      limits: const SourceHealthProbeLimits(maxConcurrentSources: 2),
    );
    final cancellation = SourceHealthCancellationToken();
    final sources = List<SourceManifest>.generate(
      4,
      (index) => SourceManifest(
        id: 'cancel-$index',
        name: 'Cancel $index',
        homepage: 'https://cancel-$index.example.com/',
        engine: const SourceEngineDescriptor(
          rawType: 'web-embed',
          kind: SourceEngineKind.webEmbed,
        ),
      ),
    );
    try {
      final pending = probe.checkVideoSources(
        sources,
        cancellationToken: cancellation,
      );
      await entered.future.timeout(const Duration(seconds: 1));
      cancellation.cancel();
      final results = await pending;
      expect(results, hasLength(sources.length));
      expect(
        results,
        everyElement(
          predicate<SourceHealthCheckResult>(
            (result) =>
                result.status == SourceHealthStatus.notTested &&
                result.reason == SourceHealthReason.cancelled,
          ),
        ),
      );
    } finally {
      probe.dispose();
    }
  });

  test('unsupported source engines remain not tested without network calls', () async {
    final adapter = _FakeHttpAdapter((request) => _response(200, 'unexpected'));
    final probe = _probeWithAdapter(adapter);
    const source = SourceManifest(
      id: 'unsupported-source',
      name: 'Unsupported source',
      engine: SourceEngineDescriptor(
        rawType: 'future-engine',
        kind: SourceEngineKind.unsupported,
      ),
    );

    try {
      final result = await probe.checkVideoSource(source);

      expect(result.status, SourceHealthStatus.notTested);
      expect(result.reason, SourceHealthReason.unsupportedEngine);
      expect(adapter.requests, isEmpty);
    } finally {
      probe.dispose();
    }
  });

  test('Stremio HTML challenge remains temporarily blocked', () async {
    final adapter = _FakeHttpAdapter(
      (_) => _response(
        200,
        'Just a moment... checking your browser',
        headers: <String, List<String>>{
          'server': <String>['cloudflare'],
        },
      ),
    );
    final probe = _probeWithAdapter(adapter);

    try {
      final result = await probe.checkVideoSource(_stremioSource());

      expect(result.status, SourceHealthStatus.temporarilyBlocked);
      expect(result.reason, SourceHealthReason.cloudflare);
    } finally {
      probe.dispose();
    }
  });

  test('Anime Site checks its homepage origin without inventing a title route', () async {
    final adapter = _FakeHttpAdapter((request) => _response(200, ''));
    final probe = _probeWithAdapter(adapter);
    const source = SourceManifest(
      id: 'anime-site',
      name: 'Anime Site',
      homepage: 'https://anime.example.com/watch/a-title',
      engine: SourceEngineDescriptor(
        rawType: 'animepahe',
        kind: SourceEngineKind.animeSite,
        endpoint: 'https://anime.example.com/api',
      ),
    );

    try {
      final result = await probe.checkVideoSource(source);

      expect(result.status, SourceHealthStatus.reachable);
      expect(adapter.requests.single.method, 'HEAD');
      expect(adapter.requests.single.uri.path.contains('/watch/'), isFalse);
    } finally {
      probe.dispose();
    }
  });
}



class _FakeHttpAdapter implements HttpClientAdapter {
  _FakeHttpAdapter(this.respond);

  final FutureOr<ResponseBody> Function(RequestOptions request) respond;
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    final response = Future<ResponseBody>.sync(() => respond(options));
    if (cancelFuture == null) return response;
    return Future.any<ResponseBody>(<Future<ResponseBody>>[
      response,
      cancelFuture.then<ResponseBody>(
        (_) => throw StateError('HTTP request cancelled by test adapter.'),
      ),
    ]);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _response(
  int status,
  String text, {
  Map<String, List<String>> headers = const <String, List<String>>{},
}) => ResponseBody.fromString(text, status, headers: headers);

ResponseBody _rangeResponse() => _response(206,'x',headers:<String,List<String>>{
  'content-range':<String>['bytes 0-0/1024'],'content-length':<String>['1'],
});

ResponseBody _jsonResponse(int status, Map<String, dynamic> value) =>
    ResponseBody.fromString(
      jsonEncode(value),
      status,
      headers: <String, List<String>>{
        Headers.contentTypeHeader: <String>[Headers.jsonContentType],
      },
    );

SourceHealthProbeService _probeWithAdapter(
  _FakeHttpAdapter adapter, {
  QuickJsProviderRuntime? runtime,
  SourceHealthProbeLimits limits = const SourceHealthProbeLimits(),
}) {
  final dio = Dio();
  dio.httpClientAdapter = adapter;
  return SourceHealthProbeService(
    dio: dio,
    quickJsRuntime: runtime ?? _FakeQuickJsProviderRuntime(),
    hostPolicy: const SourceHostPolicy(resolveDns: false),
    limits: limits,
  );
}

SourceManifest _stremioSource() => const SourceManifest(
  id: 'stremio-addon',
  name: 'Stremio Add-on',
  engine: SourceEngineDescriptor(
    rawType: 'stremio',
    kind: SourceEngineKind.stremio,
    endpoint: 'https://addon.example.com/addon/manifest.json',
  ),
);

Map<String, dynamic> _stremioManifest({
  List<String> idPrefixes = const <String>['tt'],
}) => <String, dynamic>{
  'id': 'org.example.addon',
  'resources': <Object?>[
    <String, Object?>{'name': 'catalog', 'types': <String>['movie']},
    <String, Object?>{
      'name': 'stream',
      'types': <String>['movie'],
      'idPrefixes': idPrefixes,
    },
  ],
  'catalogs': <Object?>[
    <String, Object?>{'type': 'movie', 'id': 'popular'},
  ],
};

_FakeHttpAdapter _stremioAdapter({
  Map<String, dynamic>? streamBody,
  int streamStatus = 200,
  String? streamBodyText,
}) => _FakeHttpAdapter((request) {
  switch (request.uri.path) {
    case '/addon/manifest.json':
      return _jsonResponse(200, _stremioManifest());
    case '/addon/catalog/movie/popular.json':
      return _jsonResponse(200, <String, dynamic>{
        'metas': <Object?>[
          <String, Object?>{'id': 'tt12345', 'type': 'movie'},
        ],
      });
    case '/addon/stream/movie/tt12345.json':
      return streamBody == null
          ? _response(streamStatus, streamBodyText ?? '')
          : _jsonResponse(streamStatus, streamBody);
    default:
      return _response(404, 'not found');
  }
});

class _OrderedSourceHealthProbeService extends SourceHealthProbeService {
  _OrderedSourceHealthProbeService({
    required this.gates,
    required this.started,
  });

  final Map<String, Completer<SourceHealthCheckResult>> gates;
  final List<String> started;

  @override
  Future<SourceHealthCheckResult> checkVideoSource(
    SourceManifest source, {
    SourceHealthCancellationToken? cancellationToken,
  }) {
    started.add(source.id);
    return gates[source.id]!.future;
  }

  @override
  void dispose() {}
}

SourceHealthCheckResult _healthyResult(SourceManifest source) =>
    SourceHealthCheckResult(
      id: source.stableKey,
      name: source.name,
      engineLabel: 'javascript',
      status: SourceHealthStatus.healthy,
      reason: SourceHealthReason.streamsExtracted,
      elapsed: Duration(milliseconds: 5),
      extractedStreamCount: 1,
      videoSource: source,
    );


class _SingleStreamQuickJsProviderRuntime extends QuickJsProviderRuntime {
  _SingleStreamQuickJsProviderRuntime({required this.streamUrl,required this.container});
  final String streamUrl;
  final String container;
  @override
  Future<dynamic> call(SourceManifest source,String method,List<Object?> arguments,
      {Duration timeout=const Duration(seconds:65),CancelToken? cancelToken}) async {
    switch(method) {
      case 'getInfo': return <String,Object?>{'name':source.name};
      case 'search': return <Map<String,Object?>>[<String,Object?>{'id':'sample','url':'https://listing.example.com/movie'}];
      case 'getVideoSources': return <Map<String,Object?>>[<String,Object?>{'url':streamUrl,'container':container}];
      default: throw UnsupportedError('Unexpected fake method: $method');
    }
  }
  @override
  void dispose() {}
}

class _SearchOnlyQuickJsProviderRuntime extends QuickJsProviderRuntime {
  @override
  Future<dynamic> call(
    SourceManifest source,
    String method,
    List<Object?> arguments, {
    Duration timeout = const Duration(seconds: 65),
    CancelToken? cancelToken,
  }) async {
    switch (method) {
      case 'getInfo':
        return <String, Object?>{'name': source.name};
      case 'search':
        return <Map<String, Object?>>[
          <String, Object?>{
            'id': 'sample-series',
            'url': 'https://listing.example.com/series',
          },
        ];
      case 'getDetail':
        throw StateError('No detail contract in this test provider.');
      case 'getEpisodes':
        throw StateError('No episode contract in this test provider.');
      case 'getVideoSources':
        return <Object?>[];
      default:
        throw UnsupportedError('Unexpected fake provider method: $method');
    }
  }

  @override
  void dispose() {}
}
