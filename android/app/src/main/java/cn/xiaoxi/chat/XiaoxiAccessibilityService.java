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

/**
 * Reads a small text snapshot of the active window, skipping password fields.
 * 采集以 App 内「允许看屏幕和操作」开关为准（xi-phone/enabled，默认关）：
 * 开关关着时哪怕系统无障碍服务开着，也不采集、不快照、不点按，
 * 关掉时已采集的屏幕文字和节点立刻清掉。
 */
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

    /** App 内开关是否开着；拿不到一律按关（fail-closed）。 */
    private static boolean captureEnabled(Context ctx) {
        try {
            return ctx != null && ctx.getSharedPreferences("xi-phone", Context.MODE_PRIVATE)
                    .getBoolean("enabled", false);
        } catch (Exception ignored) { return false; }
    }

    private boolean captureEnabled() { return captureEnabled(this); }

    /** 清掉已采集的屏幕文字/包名/节点（关开关时调用）。 */
    public static synchronized void clearLatest() {
        latestText = "";
        latestPackage = "";
        latestAt = 0L;
        nodes.clear();
        nodeSeq = 0;
    }

    @Override public void onServiceConnected() {
        super.onServiceConnected();
        instance = this;
        if (!captureEnabled()) clearLatest();
    }

    public static boolean isReady() {
        return instance != null;
    }

    /** Numbered, clickable/editable text snapshot; ids are valid until the next snapshot. */
    public static synchronized String snapshot() {
        XiaoxiAccessibilityService s = instance;
        if (s == null || !s.captureEnabled()) return null;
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
        if (s == null || !s.captureEnabled()) return false;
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
        if (s == null || !s.captureEnabled()) return false;
        try {
            AccessibilityNodeInfo node = id > 0 ? nodes.get(id) : null;
            if (node == null) {
                AccessibilityNodeInfo root = s.getRootInActiveWindow();
                if (root == null) return false;
                node = root.findFocus(AccessibilityNodeInfo.FOCUS_INPUT);
            }
            if (node == null) return false;
            if (node.isPassword()) return false; // 密码框不读也不填
            Bundle b = new Bundle();
            b.putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, text);
            return node.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, b);
        } catch (Exception e) {
            return false;
        }
    }

    public static boolean globalBack() {
        XiaoxiAccessibilityService s = instance;
        return s != null && s.captureEnabled()
                && s.performGlobalAction(AccessibilityService.GLOBAL_ACTION_BACK);
    }

    public static boolean globalHome() {
        XiaoxiAccessibilityService s = instance;
        return s != null && s.captureEnabled()
                && s.performGlobalAction(AccessibilityService.GLOBAL_ACTION_HOME);
    }

    public static String openApp(Context ctx, String pkg) {
        if (!captureEnabled(ctx)) return "手机操控在 App 里是关着的";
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
        clearLatest();
        super.onDestroy();
    }

    @Override public void onAccessibilityEvent(AccessibilityEvent event) {
        // 开关关着：不采集，并清掉之前记的（防开关在别处被关后留尾巴）
        if (!captureEnabled()) { clearLatest(); return; }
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
        if (s == null || !s.captureEnabled()) return false;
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
