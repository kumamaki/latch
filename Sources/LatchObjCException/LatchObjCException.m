#import <Foundation/Foundation.h>
#import "LatchObjCException.h"

#ifdef DEBUG
bool LatchTryObjC(void (^body)(void)) {
    @try {
        body();
        return true;
    } @catch (NSException *exception) {
        (void)exception;
        return false;
    }
}
#endif
