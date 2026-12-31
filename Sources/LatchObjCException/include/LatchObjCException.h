#include <stdbool.h>

#ifdef DEBUG
/// Runs `body` inside an Objective-C `@try/@catch` so an `NSException`
/// cannot unwind through a Swift Concurrency frame.
bool LatchTryObjC(void (^body)(void));
#endif
