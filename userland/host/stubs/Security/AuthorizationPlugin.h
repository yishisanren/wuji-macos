#pragma once
#import <Foundation/Foundation.h>
enum { errAuthorizationSuccess = 0, kAuthorizationPluginInterfaceVersion = 0, kAuthorizationContextFlagExtractable = 1 };
typedef const char *AuthorizationString, *AuthorizationMechanismId; typedef struct { size_t length; void *data; } AuthorizationValue; typedef uint32_t AuthorizationContextFlags;
typedef uint32_t AuthorizationResult; enum { kAuthorizationResultAllow, kAuthorizationResultDeny }; typedef struct eng *AuthorizationEngineRef; typedef void *AuthorizationPluginRef, *AuthorizationMechanismRef;
typedef struct { uint32_t version; OSStatus (*SetResult)(AuthorizationEngineRef, AuthorizationResult); OSStatus (*DidDeactivate)(AuthorizationEngineRef);
OSStatus (*SetContextValue)(AuthorizationEngineRef, AuthorizationString, AuthorizationContextFlags, const AuthorizationValue *); } AuthorizationCallbacks;
typedef struct { uint32_t version; OSStatus (*PluginDestroy)(AuthorizationPluginRef); OSStatus (*MechanismCreate)(AuthorizationPluginRef, AuthorizationEngineRef, AuthorizationMechanismId, AuthorizationMechanismRef *);
OSStatus (*MechanismInvoke)(AuthorizationMechanismRef); OSStatus (*MechanismDeactivate)(AuthorizationMechanismRef); OSStatus (*MechanismDestroy)(AuthorizationMechanismRef); } AuthorizationPluginInterface;
