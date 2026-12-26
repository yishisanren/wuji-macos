#pragma once
#import <Foundation/Foundation.h>
typedef const struct sc *SecCodeRef; typedef const struct ssc *SecStaticCodeRef; typedef const struct sr *SecRequirementRef; typedef uint32_t SecCSFlags;
enum : SecCSFlags { kSecCSDefaultFlags = 0, kSecCSStrictValidate = 1 << 4 }; enum { errSecSuccess = 0 };
extern "C" { extern const void *const kSecRandomDefault; extern const CFStringRef kSecGuestAttributeAudit; int SecRandomCopyBytes(const void *, size_t, void *) __attribute__((warn_unused_result));
OSStatus SecCodeCopyGuestWithAttributes(SecCodeRef, CFDictionaryRef, SecCSFlags, SecCodeRef *); OSStatus SecRequirementCreateWithString(CFStringRef, SecCSFlags, SecRequirementRef *);
OSStatus SecCodeCheckValidity(SecCodeRef, SecCSFlags, SecRequirementRef); OSStatus SecStaticCodeCreateWithPath(CFURLRef, SecCSFlags, SecStaticCodeRef *); OSStatus SecStaticCodeCheckValidity(SecStaticCodeRef, SecCSFlags, SecRequirementRef); }
