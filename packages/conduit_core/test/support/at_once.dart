import 'dart:async';

/// Runs [body] with every timer of exactly [wait] over at once: for a test of
/// what comes after a wait that real sockets or storage keep off fake time.
T withoutWaiting<T>(Duration wait, T Function() body) => runZoned(
  body,
  zoneSpecification: ZoneSpecification(
    createTimer: (_, parent, zone, duration, callback) => parent.createTimer(
      zone,
      duration == wait ? Duration.zero : duration,
      callback,
    ),
  ),
);
