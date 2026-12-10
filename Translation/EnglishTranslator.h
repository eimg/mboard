#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
@interface EnglishTranslator : NSObject
- (nullable instancetype)initWithDirectory:(NSString *)directory error:(NSError **)error;
// The callback receives the next layer's estimated scratch space in bytes.
- (nullable NSString *)translate:(NSString *)text cancelled:(BOOL (^)(NSUInteger))cancelled error:(NSError **)error;
@end
NS_ASSUME_NONNULL_END
