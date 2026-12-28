package cn.xiaoxi.chat;

import android.content.Context;

/** 占位：悬浮提示还没搬过来，先用系统通知提示。 */
final class PhoneOverlay {
    private PhoneOverlay() {}

    static boolean canShow(Context context) {
        return false;
    }

    static void show(Context context, String text, boolean done, long autoHideMs) {
    }
}
