package cn.xiaoxi.chat;

import android.accessibilityservice.AccessibilityService;
import android.content.Context;
import android.content.Intent;
import android.graphics.Rect;
import android.os.Bundle;
import android.view.accessibility.AccessibilityEvent;
import android.view.accessibility.AccessibilityNodeInfo;

import java.util.HashMap;
import java.util.Map;

/** Reads a small text snapshot of the active window, skipping password fields. */
public class XiaoxiAccessibilityService extends AccessibilityService {
    private static volatile String latestText = "";
    private static volatile String latestPackage = "";
    private static volatile long latestAt = 0L;
    private static volatile XiaoxiAccessibilityService instance;
    private static final Map<Integer, AccessibilityNodeInfo> nodes = new HashMap<>();
    private static int nodeSeq = 0;
    private long lastCaptureAt = 0L;

    public static String getLatestText() { return latestText; }
    public static String getLatestPackage() { return latestPackage; }
    public static long getLatestAt() { return latestAt; }

    @Override public void onServiceConnected() {
        super.onServiceConnected();
        instance = this;
    }

    public static boolean isReady() {
        return instance != null;
    }

    /** Numbered, clickable/editable text snapshot; ids are valid until the next snapshot. */
    public static synchronized String snapshot() {
        XiaoxiAccessibilityService s = instance;
        if (s == null) return null;
        try {
            AccessibilityNodeInfo root = s.getRootInActiveWindow();
            if (root == null) return null;
            nodes.clear();
            nodeSeq = 0;
            StringBuilder out = new StringBuilder();
            CharSequence pkg = root.getPackageName();
            if (pkg != null) out.append("package: ").append(pkg).append("\n");
            collectNodes(root, out, 0);
            if (out.length() > 8000) out.setLength(8000);
            return out.toString();
        } catch (Exception e) {
            return null;
        }
    }

    private static void collectNodes(AccessibilityNodeInfo node, StringBuilder out, int depth) {
        if (node == null || depth > 14 || out.length() >= 8000) return;
        try {
            int id = ++nodeSeq;
            nodes.put(id, node);
            boolean password = node.isPassword();
            CharSequence text = password ? null : node.getText();
            CharSequence desc = password ? null : node.getContentDescription();
            Rect r = new Rect();
            node.getBoundsInScreen(r);
            boolean clickable = node.isClickable();
            boolean editable = node.isEditable();
            if ((text != null && text.length() > 0) || clickable || editable || password) {
                out.append('#').append(id).append(' ');
                if (text != null) out.append(text.toString().replace('\n', ' '));
                if (desc != null && desc.length() > 0) out.append(" [").append(desc).append(']');
                out.append(" (").append(r.left).append(',').append(r.top).append(',')
                        .append(r.right).append(',').append(r.bottom).append(')');
                if (clickable) out.append(" click");
                if (editable) out.append(" edit");
                if (password) out.append(" pwd(内容已隐藏)");
                out.append('\n');
            }
            int count = node.getChildCount();
            for (int i = 0; i < count && out.length() < 8000; i++) {
                collectNodes(node.getChild(i), out, depth + 1);
            }
        } catch (Exception ignored) {}
    }

    public static synchronized boolean clickNode(int id) {
        XiaoxiAccessibilityService s = instance;
        if (s == null) return false;
        AccessibilityNodeInfo node = nodes.get(id);
        if (node == null) return false;
        try {
            if (node.isClickable() && node.performAction(AccessibilityNodeInfo.ACTION_CLICK)) return true;
            AccessibilityNodeInfo parent = node.getParent();
            for (int i = 0; parent != null && i < 3; i++) {
                if (parent.isClickable() && parent.performAction(AccessibilityNodeInfo.ACTION_CLICK)) return true;
                parent = parent.getParent();
            }
            return node.performAction(AccessibilityNodeInfo.ACTION_CLICK);
        } catch (Exception e) {
            return false;
        }
    }

    public static synchronized boolean inputText(String text, int id) {
        XiaoxiAccessibilityService s = instance;
        if (s == null) return false;
        try {
            AccessibilityNodeInfo node = id > 0 ? nodes.get(id) : null;
            if (node == null) {
                AccessibilityNodeInfo root = s.getRootInActiveWindow();
                if (root == null) return false;
                node = root.findFocus(AccessibilityNodeInfo.FOCUS_INPUT);
            }
            if (node == null) return false;
            Bundle b = new Bundle();
            b.putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, text);
            return node.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, b);
        } catch (Exception e) {
            return false;
        }
    }

    public static boolean globalBack() {
        XiaoxiAccessibilityService s = instance;
        return s != null && s.performGlobalAction(AccessibilityService.GLOBAL_ACTION_BACK);
    }

    public static boolean globalHome() {
        XiaoxiAccessibilityService s = instance;
        return s != null && s.performGlobalAction(AccessibilityService.GLOBAL_ACTION_HOME);
    }

    public static String openApp(Context ctx, String pkg) {
        if (ctx == null || pkg == null || pkg.length() == 0) return "缺少包名";
        try {
            Intent intent = ctx.getPackageManager().getLaunchIntentForPackage(pkg);
            if (intent == null) return "没找到这个应用：" + pkg;
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            ctx.startActivity(intent);
            return "已打开 " + pkg;
        } catch (Exception e) {
            return "打开失败：" + e.getClass().getSimpleName();
        }
    }

    @Override public void onDestroy() {
        if (instance == this) instance = null;
        super.onDestroy();
    }

    @Override public void onAccessibilityEvent(AccessibilityEvent event) {
        if (event == null) return;
        if (event.getPackageName() != null && event.getPackageName().toString().equals(getPackageName())) return;
        long now = System.currentTimeMillis();
        if (now - lastCaptureAt < 800) return;
        lastCaptureAt = now;
        try {
            AccessibilityNodeInfo root = getRootInActiveWindow();
            if (root == null) return;
            CharSequence rootPackage = root.getPackageName();
            if (rootPackage != null && rootPackage.toString().equals(getPackageName())) return;
            StringBuilder out = new StringBuilder();
            collect(root, out, 0);
            String text = out.toString().trim();
            if (text.isEmpty()) return;
            latestText = text.length() > 1600 ? text.substring(0, 1600) : text;
            latestPackage = event.getPackageName() == null ? "" : event.getPackageName().toString();
            latestAt = now;
        } catch (Exception ignored) {}
    }

    private void collect(AccessibilityNodeInfo node, StringBuilder out, int depth) {
        if (node == null || depth > 9 || out.length() >= 1600) return;
        try {
            if (!node.isPassword()) {
                CharSequence text = node.getText();
                if (text != null && text.length() > 0) append(out, text.toString());
                CharSequence desc = node.getContentDescription();
                if (desc != null && desc.length() > 0) append(out, desc.toString());
            }
            int count = node.getChildCount();
            for (int i = 0; i < count && out.length() < 1600; i++) {
                collect(node.getChild(i), out, depth + 1);
            }
        } catch (Exception ignored) {}
    }

    private void append(StringBuilder out, String text) {
        if (text == null || text.trim().isEmpty()) return;
        if (out.length() > 0) out.append(' ');
        out.append(text.trim());
    }

    public static boolean captureScreenshot(java.util.function.Consumer<String> cb) {
        final XiaoxiAccessibilityService s = instance;
        if (s == null) return false;
        if (android.os.Build.VERSION.SDK_INT < 30) return false;
        try {
            s.takeScreenshot(android.view.Display.DEFAULT_DISPLAY, s.getMainExecutor(),
                new TakeScreenshotCallback() {
                    @Override public void onSuccess(ScreenshotResult result) {
                        try {
                            android.graphics.Bitmap hw = android.graphics.Bitmap.wrapHardwareBuffer(
                                result.getHardwareBuffer(), result.getColorSpace());
                            if (hw == null) { cb.accept(null); return; }
                            android.graphics.Bitmap bmp = hw.copy(android.graphics.Bitmap.Config.ARGB_8888, false);
                            result.getHardwareBuffer().close();
                            if (bmp == null) { cb.accept(null); return; }
                            java.io.File dir = new java.io.File(s.getFilesDir(), "screenshots");
                            dir.mkdirs();
                            java.io.File f = new java.io.File(dir, "shot-" + System.currentTimeMillis() + ".png");
                            java.io.FileOutputStream out = new java.io.FileOutputStream(f);
                            bmp.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, out);
                            out.close();
                            bmp.recycle();
                            cb.accept(f.getAbsolutePath());
                        } catch (Exception e) { cb.accept(null); }
                    }
                    @Override public void onFailure(int code) { cb.accept(null); }
                });
            return true;
        } catch (Exception e) { return false; }
    }

    @Override public void onInterrupt() {}
}
