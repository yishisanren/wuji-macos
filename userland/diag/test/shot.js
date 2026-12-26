// osascript -l JavaScript shot.js OUT.bmp: the picture on the panel (1600x2560 BGRA), read from the display hand-off's scanout memory (root).
ObjC.import('Foundation');
ObjC.bindFunction('IOServiceMatching', ['void*', ['char*']]);
ObjC.bindFunction('IOServiceGetMatchingService', ['uint32', ['uint32', 'void*']]);
ObjC.bindFunction('IOServiceOpen', ['int', ['uint32', 'uint32', 'uint32', 'uint32*']]);
ObjC.bindFunction('IOConnectMapMemory64', ['int', ['uint32', 'uint32', 'uint32', 'uint64*', 'uint64*', 'uint32']]);
ObjC.bindFunction('IOServiceClose', ['int', ['uint32']]);
ObjC.bindFunction('mach_task_self', ['uint32', []]);
ObjC.bindFunction('memcpy', ['void*', ['void*', 'uint64', 'uint64']]);
function run(argv) {
  var bytes = 1600 * 2560 * 4, c = Ref('uint32'), at = Ref('uint64'), size = Ref('uint64');
  var s = $.IOServiceGetMatchingService(0, $.IOServiceMatching('AGXAccelerator'));
  var r = $.IOServiceOpen(s, $.mach_task_self(), 0x4148, c);
  if (r) return 'open ' + r + ' service ' + s;
  r = $.IOConnectMapMemory64(c[0], 0x5343, $.mach_task_self(), at, size, 1);
  if (r || size[0] < bytes) return 'map ' + r + ' size ' + size[0];
  var d = $.NSMutableData.dataWithLength(bytes);
  $.memcpy(d.mutableBytes, at[0], bytes);
  $.IOServiceClose(c[0]);
  var f = $.NSMutableData.alloc.initWithBase64EncodedStringOptions('Qk02APoAAAAAADYAAAAoAAAAQAYAAAD2//8BACAAAAAAAAAA+gAAAAAAAAAAAAAAAAAAAAAA', 0);
  f.appendData(d);
  return 'ok ' + f.writeToFileAtomically(argv[0], false) + ' ' + f.length;
}
