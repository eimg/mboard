#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
@interface NaraRecognizer : NSObject
- (nullable instancetype)initWithDirectory:(NSString *)directory error:(NSError **)error;
- (nullable NSString *)transcribe:(NSData *)samples cancelled:(BOOL (^)(void))cancelled error:(NSError **)error;
@end
NS_ASSUME_NONNULL_END
