#pragma once
#import <Foundation/Foundation.h>
extern NSString *const kODRecordTypeUsers; enum { kODNodeTypeLocalNodes = 0x2200, kODErrorCredentialsInvalid = 5000 };
@interface ODSession : NSObject + (instancetype)defaultSession; @end
@interface ODRecord : NSObject - (BOOL)verifyPassword:(NSString *)p error:(NSError **)e; - (NSArray *)valuesForAttribute:(NSString *)a error:(NSError **)e; @end
@interface ODNode : NSObject + (instancetype)nodeWithSession:(ODSession *)s type:(uint32_t)t error:(NSError **)e; - (ODRecord *)recordWithRecordType:(NSString *)t name:(NSString *)n attributes:(id)a error:(NSError **)e; @end
