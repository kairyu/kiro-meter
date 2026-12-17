// Ask a running Kiro Meter to show the overlays for 3 seconds (development aid).
// Usage: osascript -l JavaScript helper/scripts/preview.js
ObjC.import("Foundation");
$.NSDistributedNotificationCenter.defaultCenter.postNotificationNameObjectUserInfoDeliverImmediately(
  "me.kairyu.kiro-meter.preview",
  $(),
  $(),
  true,
);
