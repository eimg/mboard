#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
/// Confined to the reader's serial inference queue.
@interface Nara : NSObject
- (nullable instancetype)initWithVoice:(NSURL *)folder resources:(NSURL *)resources error:(NSError **)error;
/// A new input replaces the stream. Empty data indicates end of stream.
- (nullable NSData *)next:(nullable NSString *)input wide:(BOOL)wide error:(NSError **)error;
@property(nonatomic, readonly) BOOL phraseEnd;
@property(nonatomic, readonly) BOOL sentenceEnd;
- (void)discardText;
@end
NS_ASSUME_NONNULL_END
