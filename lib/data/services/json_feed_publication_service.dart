import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:dio/dio.dart';

/// Uploads an exported JSON Feed to a user-supplied HTTPS WebDAV directory.
///
/// This is intentionally separate from the private backup service: it never
/// reads backup configuration or stored credentials. Credentials passed here
/// are used for one request only and are not persisted.
class JsonFeedPublicationService {
  JsonFeedPublicationService({Dio? dio}) : _dio = dio ?? Dio() {
    _dio.options.connectTimeout ??= const Duration(seconds: 15);
    _dio.options.sendTimeout ??= const Duration(seconds: 30);
    _dio.options.receiveTimeout ??= const Duration(seconds: 30);
  }

  final Dio _dio;

  /// Random per-publish file name, isolated from other accounts/tags.
  static String fileNameForTagId(int tagId) {
    final random = Random.secure();
    final token = List.generate(
      16,
      (_) => random.nextInt(16).toRadixString(16),
    ).join();
    return 'reeder-tag-$tagId-$token.json';
  }

  /// Validates and normalizes a user-provided public WebDAV directory URL.
  ///
  /// Only HTTPS is accepted. Embedded credentials, query strings, fragments
  /// and `..` path segments are rejected to avoid leaking secrets or writing
  /// outside the chosen directory.
  static Uri resolveDirectory(String directoryUrl) {
    final raw = directoryUrl.trim();
    final uri = Uri.tryParse(raw);
    if (uri == null ||
        uri.scheme.toLowerCase() != 'https' ||
        uri.host.isEmpty) {
      throw const FormatException('Enter a valid HTTPS WebDAV directory URL');
    }
    if (uri.userInfo.isNotEmpty || uri.hasQuery || uri.hasFragment) {
      throw const FormatException(
        'WebDAV directory URL must not include credentials, query or fragment',
      );
    }
    final schemeEnd = raw.indexOf('://');
    final pathStart = raw.indexOf('/', schemeEnd < 0 ? 0 : schemeEnd + 3);
    if (pathStart >= 0) {
      for (final segment in raw.substring(pathStart).split('/')) {
        final decoded = Uri.decodeComponent(segment);
        if (decoded == '.' || decoded == '..') {
          throw const FormatException(
              'WebDAV directory URL contains an invalid path');
        }
      }
    }
    final normalized = raw.endsWith('/') ? raw : '$raw/';
    return Uri.parse(normalized);
  }

  /// Builds the target file URI inside [directoryUrl].
  static Uri targetUri({
    required String directoryUrl,
    required String fileName,
  }) {
    final validName = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]*\.json$');
    if (!validName.hasMatch(fileName) || fileName.contains('..')) {
      throw const FormatException('Invalid JSON Feed file name');
    }
    return resolveDirectory(directoryUrl).resolve(fileName);
  }

  /// Publishes [feedJson] via HTTP PUT and returns the public file URL.
  ///
  /// Redirects are not followed so Basic credentials cannot be forwarded to a
  /// different host; a non-2xx response is treated as a failure.
  Future<Uri> publishTagFeed({
    required String feedJson,
    required String directoryUrl,
    required String fileName,
    String username = '',
    String password = '',
  }) async {
    final target = targetUri(directoryUrl: directoryUrl, fileName: fileName);
    final bytes = Uint8List.fromList(utf8.encode(feedJson));
    await _dio.putUri<void>(
      target,
      data: bytes,
      options: Options(
        headers: {
          Headers.contentLengthHeader: bytes.length,
          if (username.isNotEmpty || password.isNotEmpty)
            HttpHeaders.authorizationHeader:
                'Basic ${base64Encode(utf8.encode('$username:$password'))}',
        },
        contentType: 'application/feed+json',
        followRedirects: false,
        validateStatus: (status) =>
            status != null && status >= 200 && status < 300,
      ),
    );
    return target;
  }

}
