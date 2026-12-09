#import "NaraRecognizer.h"
#import "RajRecognizer.h"
#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
@interface Recognizer : NSObject
- (nullable instancetype)initWithModel:(NSString *)path error:(NSError **)error;
- (nullable NSArray<NSNumber *> *)frameIDsForSamples:(NSData *)samples error:(NSError **)error;
@end
NS_ASSUME_NONNULL_END
