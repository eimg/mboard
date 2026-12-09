#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
@interface RajRecognizer : NSObject
- (nullable instancetype)initWithModel:(NSString *)model
                             projector:(NSString *)projector
                                 error:(NSError **)error;
- (nullable NSString *)transcribe:(NSData *)samples
                        cancelled:(BOOL (^)(void))cancelled
                            error:(NSError **)error;
@end
NS_ASSUME_NONNULL_END
