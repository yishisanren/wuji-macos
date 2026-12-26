// osascript -l JavaScript shade.js SECONDS SHADE      as the console user: covers the main display, 0 black to 100 white, and says when. Over the
// menu bar and the Dock; touches go through.
ObjC.import('Cocoa');
function run(a) {
  $.NSApplication.sharedApplication.setActivationPolicy(1);
  const w = $.NSWindow.alloc.initWithContentRectStyleMaskBackingDefer($.NSScreen.mainScreen.frame, 0, 2, false);
  w.level = 1000;
  w.ignoresMouseEvents = true;
  w.backgroundColor = $.NSColor.colorWithDeviceWhiteAlpha(a[1] / 100, 1);
  w.orderFrontRegardless;
  w.display;
  console.log(new Date().toTimeString().slice(0, 8) + ' shade ' + a[1]);
  $.NSRunLoop.currentRunLoop.runUntilDate($.NSDate.dateWithTimeIntervalSinceNow(Number(a[0])));
}
