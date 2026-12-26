// osascript -l JavaScript gltest.js [nofake]: OpenGL over Metal: pretend the vendor is one the renderer knows, then create a context and draw offscreen.
ObjC.import('Foundation'); ObjC.import('Metal'); ObjC.import('OpenGL'); ObjC.import('AppKit');
ObjC.bindFunction('class_getInstanceMethod', ['void*', ['id', 'SEL']]);
ObjC.bindFunction('method_exchangeImplementations', ['void', ['void*', 'void*']]);
ObjC.bindFunction('object_getClass', ['id', ['id']]);
ObjC.bindFunction('glGetString', ['char*', ['uint32']]);
ObjC.bindFunction('glGetError', ['uint32', []]);
ObjC.bindFunction('glClearColor', ['void', ['float', 'float', 'float', 'float']]);
ObjC.bindFunction('glClear', ['void', ['uint32']]);
ObjC.bindFunction('glGenTextures', ['void', ['int', 'uint32*']]);
ObjC.bindFunction('glBindTexture', ['void', ['uint32', 'uint32']]);
ObjC.bindFunction('glTexImage2D', ['void', ['uint32', 'int', 'int', 'int', 'int', 'int', 'uint32', 'uint32', 'void*']]);
ObjC.bindFunction('glGenFramebuffers', ['void', ['int', 'uint32*']]);
ObjC.bindFunction('glBindFramebuffer', ['void', ['uint32', 'uint32']]);
ObjC.bindFunction('glFramebufferTexture2D', ['void', ['uint32', 'uint32', 'uint32', 'uint32', 'int']]);
ObjC.bindFunction('glCheckFramebufferStatus', ['uint32', ['uint32']]);
ObjC.bindFunction('glReadPixels', ['void', ['int', 'int', 'int', 'int', 'uint32', 'uint32', 'void*']]);
function run(argv) {
  var o = [], d = $.MTLCreateSystemDefaultDevice();
  o.push('vendor ' + d.vendorName.js);
  if (argv[0] != 'nofake') {
    ObjC.registerSubclass({name: 'FakeVendor', methods: {vendorName: {types: ['id', []], implementation: function () { return $('NVIDIA'); }}}});
    $.method_exchangeImplementations($.class_getInstanceMethod($.object_getClass(d), 'vendorName'), $.class_getInstanceMethod($.FakeVendor, 'vendorName'));
    o.push('now ' + d.vendorName.js);
  }
  var attrs = $.NSMutableData.dataWithLength(64), a = [99, 0x3200, 73, 0];   // NSOpenGLPFAOpenGLProfile 3.2 core, accelerated
  var f = $.NSOpenGLPixelFormat.alloc.initWithAttributes(a);
  o.push('format ' + (f.js === undefined ? 'nil' : 'ok'));
  var c = $.NSOpenGLContext.alloc.initWithFormatShareContext(f, $());
  c.makeCurrentContext;
  o.push('renderer ' + $.glGetString(0x1F01) + ' / ' + $.glGetString(0x1F00) + ' / ' + $.glGetString(0x1F02));
  var t = Ref('uint32'), b = Ref('uint32'), px = $.NSMutableData.dataWithLength(4);
  $.glGenTextures(1, t); $.glBindTexture(0x0DE1, t[0]); $.glTexImage2D(0x0DE1, 0, 0x8058, 64, 64, 0, 0x1908, 0x1401, $());
  $.glGenFramebuffers(1, b); $.glBindFramebuffer(0x8D40, b[0]); $.glFramebufferTexture2D(0x8D40, 0x8CE0, 0x0DE1, t[0], 0);
  o.push('fbo ' + $.glCheckFramebufferStatus(0x8D40).toString(16));
  $.glClearColor(0.25, 0.5, 0.75, 1); $.glClear(0x4000); $.glReadPixels(5, 5, 1, 1, 0x1908, 0x1401, px.mutableBytes);
  o.push('pixel ' + px.description.js + ' error ' + $.glGetError());
  return o.join('\n');
}
