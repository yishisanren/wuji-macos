// osascript -l JavaScript bright.js DISPLAY LEVEL|on|off      see measure.sh. DisplayServices.framework, private: the slider's and the switch's own
// functions (0x21FF8D8FC, 0x21FF8DF3C in 26C5035r). A plain number is taken as let go, so the system learns from it (CoreBrightness 0x1BE6FCBA8).
ObjC.bindFunction('dlopen', ['void *', ['char *', 'int']]);
$.dlopen('/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices', 1);
ObjC.bindFunction('DisplayServicesSetBrightness', ['int', ['uint32', 'float']]);
ObjC.bindFunction('DisplayServicesEnableAmbientLightCompensation', ['int', ['uint32', 'bool']]);
function run(a) {
  const id = Number(a[0]), to = a[1], level = Number(to);
  if (to !== 'on' && to !== 'off' && !(level > 0 && level <= 1)) throw Error('LEVEL is above 0 and up to 1: ' + to);
  const e = level ? $.DisplayServicesSetBrightness(id, level) : $.DisplayServicesEnableAmbientLightCompensation(id, to === 'on');
  if (e) throw Error('error ' + e);
  return new Date().toTimeString().slice(0, 8) + ' set ' + to;
}
