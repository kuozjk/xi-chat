package cn.xiaoxi.chat;

import android.app.Notification;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.Context;
import android.content.Intent;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.util.Log;
import android.widget.Toast;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.BufferedReader;
import java.io.BufferedWriter;
import java.io.File;
import java.io.FileOutputStream;
import java.io.InputStreamReader;
import java.io.OutputStreamWriter;
import java.net.InetAddress;
import java.net.ServerSocket;
import java.net.Socket;
import java.nio.charset.StandardCharsets;
import java.util.UUID;

/**
 * Minimal MCP phone bridge hosted by the app. The engine's relay connects to
 * this localhost socket and forwards MCP JSON-RPC; tools act through the
 * enabled XiaoxiAccessibilityService. The random token is written only into
 * the app's private engine rootfs.
 */
public final class PhoneBridge {
    private static final String TAG = "XiaoxiPhoneBridge";
    private static volatile boolean started = false;
    private static volatile ServerSocket server;
    private static volatile String token = "";
    private static Context appContext;
    private static final Handler MAIN = new Handler(Looper.getMainLooper());
    private static final String NOTIFY_CHANNEL = "xiaoxi-phone-control-v3";
    private static volatile int indicatorGen = 0;
    private static volatile boolean phoneActive = false;
    // 用户在悬浮窗点了停止：后续手机工具一律拦下（当前这一步是短动作，
    // 拦不住也无需拦，下一步起真停）。这轮结束（phone-run-end/超时）
    // 或点「重新开始」后清掉，不挡下一轮。
    private static volatile boolean userStopped = false;
    private static volatile String lastStep = "操作";

    private PhoneBridge() {}

    public static synchronized void start(Context context) {
        if (started) return;
        started = true;
        appContext = context.getApplicationContext();
        PhoneOverlay.setListener(new PhoneOverlay.Listener() {
            @Override public void onStop() {
                userStopped = true;
                phoneActive = false;
                indicatorGen++; // 90 秒超时别把「已停止」改成「做完了」
                MAIN.post(new Runnable() {
                    @Override public void run() {
                        try {
                            NotificationManager nm = (NotificationManager)
                                    appContext.getSystemService(Context.NOTIFICATION_SERVICE);
                            if (nm != null) nm.cancel(4301);
                        } catch (Exception ignored) {}
                        if (PhoneOverlay.canShow(appContext)) {
                            PhoneOverlay.showStopped(appContext,
                                    "停在「" + lastStep + "」这一步，下一步不会再动");
                        }
                    }
                });
            }

            @Override public void onStoppedDismissed() {
                // 已停止卡被关掉 = 这轮翻篇，清标记不挡下一轮
                userStopped = false;
            }

            @Override public void onRestart() {
                // 原生这边没法替引擎重跑任务：清掉停止标记并回应用，
                // 让用户跟汐说一声继续，不假装已经重新开始干活。
                userStopped = false;
                PhoneOverlay.hide();
                try {
                    Intent open = new Intent(appContext, MainActivity.class);
                    open.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK
                            | Intent.FLAG_ACTIVITY_SINGLE_TOP
                            | Intent.FLAG_ACTIVITY_CLEAR_TOP);
                    appContext.startActivity(open);
                    Toast.makeText(appContext, "跟汐说一声，就能继续了",
                            Toast.LENGTH_SHORT).show();
                } catch (Exception ignored) {}
            }
        });
        token = UUID.randomUUID().toString().replace("-", "");
        Thread t = new Thread(new Runnable() {
            @Override public void run() {
                try {
                    ServerSocket ss = new ServerSocket(0, 8, InetAddress.getByName("127.0.0.1"));
                    server = ss;
                    writeBridgeConfig(ss.getLocalPort());
                    Log.i(TAG, "phone bridge listening " + ss.getLocalPort());
                    while (true) {
                        final Socket socket = ss.accept();
                        Thread c = new Thread(new Runnable() {
                            @Override public void run() { handleConnection(socket); }
                        }, "xiaoxi-phone-conn");
                        c.setDaemon(true);
                        c.start();
                    }
                } catch (Exception e) {
                    Log.w(TAG, "phone bridge stopped: " + e);
                    started = false;
                }
            }
        }, "xiaoxi-phone-bridge");
        t.setDaemon(true);
        t.start();
    }

    private static void writeBridgeConfig(int port) throws Exception {
        File file = new File(appContext.getFilesDir(), "rootfs/var/lib/dsh-app/phone/bridge.json");
        File dir = file.getParentFile();
        if (dir != null && !dir.exists()) dir.mkdirs();
        JSONObject cfg = new JSONObject();
        cfg.put("tcpPort", port);
        cfg.put("token", token);
        FileOutputStream out = new FileOutputStream(file);
        out.write(cfg.toString().getBytes(StandardCharsets.UTF_8));
        out.close();
    }

    private static void handleConnection(Socket socket) {
        try {
            socket.setTcpNoDelay(true);
            BufferedReader in = new BufferedReader(new InputStreamReader(socket.getInputStream(), StandardCharsets.UTF_8));
            BufferedWriter out = new BufferedWriter(new OutputStreamWriter(socket.getOutputStream(), StandardCharsets.UTF_8));
            String hello = in.readLine();
            if (hello == null) return;
            try {
                JSONObject h = new JSONObject(hello);
                if (h.optInt("dshPhone", 0) != 1 || !token.equals(h.optString("token", ""))) {
                    return;
                }
            } catch (Exception e) {
                return;
            }
            String line;
            while ((line = in.readLine()) != null) {
                if (line.trim().length() == 0) continue;
                String response = handleMessage(line);
                if (response != null) {
                    out.write(response);
                    out.write('\n');
                    out.flush();
                }
            }
        } catch (Exception e) {
            Log.w(TAG, "phone connection ended: " + e);
        } finally {
            try { socket.close(); } catch (Exception ignored) {}
        }
    }

    private static int indicatorStart(String tool) {
        final int gen = ++indicatorGen;
        phoneActive = true;
        final String label = toolLabel(tool);
        lastStep = label;
        MAIN.post(new Runnable() {
            @Override public void run() {
                if (PhoneOverlay.canShow(appContext)) {
                    PhoneOverlay.showRunning(appContext, "正在：" + label);
                } else {
                    showIndicator("汐正在操作手机…", "正在：" + label, true, 0);
                    try { Toast.makeText(appContext, "汐正在操作手机（想一直看到悬浮提示，请在设置里开悬浮窗权限）", Toast.LENGTH_LONG).show(); } catch (Exception ignored) {}
                }
            }
        });
        MAIN.postDelayed(new Runnable() {
            @Override public void run() {
                if (gen == indicatorGen) finishPhoneRun();
            }
        }, 90000);
        return gen;
    }

    private static void indicatorDone(final boolean error, final int gen) {
        if (gen != indicatorGen || !error || userStopped) return;
        MAIN.post(new Runnable() {
            @Override public void run() {
                if (gen != indicatorGen || userStopped) return;
                if (PhoneOverlay.canShow(appContext)) {
                    PhoneOverlay.showRunning(appContext, "有一步没成功，正在继续");
                } else {
                    showIndicator("汐正在操作手机…", "有一步没成功，正在继续", true, 0);
                }
            }
        });
    }

    private static void finishPhoneRun() {
        if (userStopped) {
            // 用户停的这轮结束了：清标记放行下一轮，但「已停止」卡
            // 留着等用户点重新开始/关闭，不改口说做完了。
            userStopped = false;
            phoneActive = false;
            indicatorGen++;
            return;
        }
        if (!phoneActive) return;
        phoneActive = false;
        indicatorGen++;
        MAIN.post(new Runnable() {
            @Override public void run() {
                if (PhoneOverlay.canShow(appContext)) {
                    PhoneOverlay.showDone(appContext, "这轮手机操控结束了", 2000);
                } else {
                    showIndicator("汐操作完了", "手机操控已结束", false, 2500);
                }
            }
        });
    }

    private static String toolLabel(String tool) {
        if ("screen".equals(tool)) return "看屏幕";
        if ("tap".equals(tool)) return "点一下";
        if ("type".equals(tool)) return "输入文字";
        if ("back".equals(tool)) return "返回";
        if ("home".equals(tool)) return "回桌面";
        if ("open".equals(tool)) return "打开应用";
        return "操作";
    }

    private static void showIndicator(String title, String text, final boolean ongoing, long cancelAfterMs) {
        try {
            NotificationManager nm = (NotificationManager) appContext.getSystemService(Context.NOTIFICATION_SERVICE);
            if (nm == null) return;
            Intent open = new Intent(appContext, MainActivity.class);
            open.addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP | Intent.FLAG_ACTIVITY_CLEAR_TOP);
            int flags = Build.VERSION.SDK_INT >= 23
                ? PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE
                : PendingIntent.FLAG_UPDATE_CURRENT;
            PendingIntent pending = PendingIntent.getActivity(appContext, 4301, open, flags);
            Notification.Builder b = new Notification.Builder(appContext);
            b.setSmallIcon(R.drawable.ic_stat_tide_x)
                .setLargeIcon(android.graphics.drawable.Icon.createWithResource(appContext, R.drawable.ic_tide_x_foreground))
                .setColor(0xFF2F9BE8)
                .setContentTitle(title)
                .setContentText(text)
                .setOngoing(ongoing)
                .setAutoCancel(!ongoing)
                .setContentIntent(pending);
            if (Build.VERSION.SDK_INT >= 26) {
                // 旧渠道清掉，旧图标通知不残留（见 MainActivity 通知处说明）
                try { nm.deleteNotificationChannel("xiaoxi-phone-control"); } catch (Exception ignored) {}
                try { nm.deleteNotificationChannel("xiaoxi-phone-control-v2"); } catch (Exception ignored) {}
                try {
                    Class<?> channelClass = Class.forName("android.app.NotificationChannel");
                    Object channel = channelClass.getConstructor(String.class, CharSequence.class, int.class)
                        .newInstance(NOTIFY_CHANNEL, "汐的手机操控", 4);
                    nm.getClass().getMethod("createNotificationChannel", channelClass).invoke(nm, channel);
                    Notification.Builder.class.getMethod("setChannelId", String.class).invoke(b, NOTIFY_CHANNEL);
                } catch (Exception ignored) {}
            }
            nm.notify(4301, b.build());
            if (!ongoing && cancelAfterMs > 0) {
                final int gen = indicatorGen;
                MAIN.postDelayed(new Runnable() {
                    @Override public void run() {
                        if (gen == indicatorGen) {
                            try {
                                NotificationManager n = (NotificationManager) appContext.getSystemService(Context.NOTIFICATION_SERVICE);
                                if (n != null) n.cancel(4301);
                            } catch (Exception ignored) {}
                        }
                    }
                }, cancelAfterMs);
            }
        } catch (Exception ignored) {}
    }

    private static String handleMessage(String line) {
        try {
            JSONObject req = new JSONObject(line);
            Object rawId = req.opt("id");
            String method = req.optString("method", "");
            if (rawId == null) return null; // notification
            JSONObject result = new JSONObject();
            if ("initialize".equals(method)) {
                result.put("protocolVersion", "2024-11-05");
                JSONObject caps = new JSONObject();
                caps.put("tools", new JSONObject());
                JSONObject experimental = new JSONObject();
                JSONObject callerCaps = new JSONObject();
                callerCaps.put("runLifecycle", 1);
                experimental.put("dsh-go/phone-caller", callerCaps);
                caps.put("experimental", experimental);
                result.put("capabilities", caps);
                JSONObject info = new JSONObject();
                info.put("name", "phone");
                info.put("version", "1.0.0");
                result.put("serverInfo", info);
            } else if ("ping".equals(method)) {
                // empty result
            } else if ("dsh-go/phone-run-end".equals(method)) {
                result.put("ok", true);
                finishPhoneRun();
            } else if ("tools/list".equals(method)) {
                result.put("tools", tools());
            } else if ("tools/call".equals(method)) {
                JSONObject params = req.optJSONObject("params");
                if (params == null) params = new JSONObject();
                result = callTool(params.optString("name", ""), params.optJSONObject("arguments"));
            } else {
                JSONObject err = new JSONObject();
                err.put("code", -32601);
                err.put("message", "Method not found: " + method);
                JSONObject resp = new JSONObject();
                resp.put("jsonrpc", "2.0");
                resp.put("id", rawId);
                resp.put("error", err);
                return resp.toString();
            }
            JSONObject resp = new JSONObject();
            resp.put("jsonrpc", "2.0");
            resp.put("id", rawId);
            resp.put("result", result);
            return resp.toString();
        } catch (Exception e) {
            try {
                JSONObject resp = new JSONObject();
                resp.put("jsonrpc", "2.0");
                resp.put("id", JSONObject.NULL);
                JSONObject err = new JSONObject();
                err.put("code", -32603);
                err.put("message", String.valueOf(e.getMessage()));
                resp.put("error", err);
                return resp.toString();
            } catch (Exception ignored) {
                return null;
            }
        }
    }

    private static JSONArray tools() throws Exception {
        JSONArray arr = new JSONArray();
        arr.put(tool("screen", "读取当前手机屏幕的可操作节点，返回 #编号、文字和是否可点击/可输入。编号只在本屏有效。", new JSONObject()));
        arr.put(tool("screenshot", "截一张当前屏幕的图（存本机，返回文件路径，需要先开手机操控总开关；敏感名单应用会拒绝）。", new JSONObject()));
        arr.put(tool("tap", "按 screen 返回的编号点击节点。", schema("id", "integer")));
        arr.put(tool("type", "把文字填到当前焦点输入框，或指定 screen 编号的输入框。", schema2("text", "string", "id", "integer")));
        arr.put(tool("back", "按系统返回键。", new JSONObject()));
        arr.put(tool("home", "回到手机桌面。", new JSONObject()));
        arr.put(tool("open", "按包名打开一个应用。", schema("package", "string")));
        return arr;
    }

    private static JSONObject tool(String name, String desc, JSONObject props) throws Exception {
        JSONObject t = new JSONObject();
        t.put("name", name);
        t.put("description", desc);
        JSONObject schema = new JSONObject();
        schema.put("type", "object");
        schema.put("properties", props);
        t.put("inputSchema", schema);
        return t;
    }

    private static JSONObject schema(String a, String type) throws Exception {
        JSONObject s = new JSONObject();
        JSONObject p = new JSONObject();
        p.put("type", type);
        s.put(a, p);
        return s;
    }

    private static JSONObject schema2(String a, String at, String b, String bt) throws Exception {
        JSONObject s = new JSONObject();
        JSONObject pa = new JSONObject();
        pa.put("type", at);
        s.put(a, pa);
        JSONObject pb = new JSONObject();
        pb.put("type", bt);
        s.put(b, pb);
        return s;
    }


    private static final String DEFAULT_BLOCKLIST = "com.android.settings,com.eg.android.AlipayGphone,com.tencent.mm,com.unionpay,com.icbc,com.chinamworld.main";

    private static boolean phoneEnabled(Context ctx) {
        try {
            return ctx.getSharedPreferences("xi-phone", Context.MODE_PRIVATE)
                .getBoolean("enabled", false);
        } catch (Exception ignored) { return false; }
    }

    private static boolean phoneBlocked(Context ctx, String pkg) {
        // 拿不到包名时按敏感处理（fail-closed），防空包名绕过
        if (pkg == null || pkg.trim().isEmpty()) return true;
        String p = pkg.trim().toLowerCase(java.util.Locale.ROOT);
        String raw = DEFAULT_BLOCKLIST;
        try {
            String custom = ctx.getSharedPreferences("xi-phone", Context.MODE_PRIVATE)
                .getString("blocklist", "");
            // 默认敏感名单不可被自定义移除，只能追加
            if (custom != null && !custom.trim().isEmpty()) raw = raw + "," + custom;
        } catch (Exception ignored) {}
        for (String item : raw.split(",")) {
            String it = item.trim().toLowerCase(java.util.Locale.ROOT);
            if (!it.isEmpty() && (p.equals(it) || p.startsWith(it + "."))) return true;
        }
        return false;
    }

    private static JSONObject callTool(String name, JSONObject args) throws Exception {
        if (args == null) args = new JSONObject();
        if (userStopped) {
            // 悬浮窗停止后真拦：不亮运行态、不执行，直接把原因回引擎
            JSONObject stopped = new JSONObject();
            JSONArray content = new JSONArray();
            JSONObject item = new JSONObject();
            item.put("type", "text");
            item.put("text", "用户在悬浮窗点了停止，这轮手机操控已停。"
                    + "不要再调用手机工具，等用户重新发话。");
            content.put(item);
            stopped.put("content", content);
            stopped.put("isError", true);
            return stopped;
        }
        int gen = indicatorStart(name);
        String text = "";
        boolean error = false;
        try {
        if (!phoneEnabled(appContext)) {
            text = "手机操控在 App 里是关着的，需要你在『生活助手 → 手机操控』里打开允许开关";
            error = true;
        } else if ("screen".equals(name) && phoneBlocked(appContext, XiaoxiAccessibilityService.getLatestPackage())) {
            text = "当前应用在敏感名单里，XiCore 不碰（可以在生活助手页的『敏感 App 黑名单』里调整）";
            error = true;
        } else if ("tap".equals(name) && phoneBlocked(appContext, XiaoxiAccessibilityService.getLatestPackage())) {
            text = "当前应用在敏感名单里，XiCore 不碰";
            error = true;
        } else if ("type".equals(name) && phoneBlocked(appContext, XiaoxiAccessibilityService.getLatestPackage())) {
            text = "当前应用在敏感名单里，XiCore 不碰";
            error = true;
        } else if ("screenshot".equals(name) && phoneBlocked(appContext, XiaoxiAccessibilityService.getLatestPackage())) {
            text = "当前应用在敏感名单里，XiCore 不碰";
            error = true;
        } else if ("back".equals(name) && phoneBlocked(appContext, XiaoxiAccessibilityService.getLatestPackage())) {
            text = "当前应用在敏感名单里，XiCore 不碰";
            error = true;
        } else if ("screenshot".equals(name)) {
            final String[] pathOut = new String[1];
            final java.util.concurrent.CountDownLatch latch = new java.util.concurrent.CountDownLatch(1);
            boolean started = XiaoxiAccessibilityService.captureScreenshot(p -> {
                pathOut[0] = p;
                latch.countDown();
            });
            if (!started) {
                text = "截不了：需要 Android 11 以上并打开无障碍服务";
                error = true;
            } else {
                latch.await(4, java.util.concurrent.TimeUnit.SECONDS);
                if (pathOut[0] != null) {
                    text = "截图存好了：" + pathOut[0];
                } else {
                    text = "截图失败或超时";
                    error = true;
                }
            }
        } else if ("screen".equals(name)) {
            String snap = XiaoxiAccessibilityService.snapshot();
            if (snap == null) {
                text = "无障碍服务没开，或当前拿不到屏幕。请在系统设置里打开汐的无障碍服务。";
                error = true;
            } else {
                text = snap;
            }
        } else if ("tap".equals(name)) {
            int id = args.optInt("id", 0);
            boolean ok = id > 0 && XiaoxiAccessibilityService.clickNode(id);
            text = ok ? "已点击" : "点击失败：编号无效或无障碍服务没开";
            error = !ok;
        } else if ("type".equals(name)) {
            boolean ok = XiaoxiAccessibilityService.inputText(args.optString("text", ""), args.optInt("id", 0));
            text = ok ? "已输入" : "输入失败：先点输入框，或无障碍服务没开";
            error = !ok;
        } else if ("back".equals(name)) {
            boolean ok = XiaoxiAccessibilityService.globalBack();
            text = ok ? "已返回" : "返回失败：无障碍服务没开";
            error = !ok;
        } else if ("home".equals(name)) {
            boolean ok = XiaoxiAccessibilityService.globalHome();
            text = ok ? "已回桌面" : "回桌面失败：无障碍服务没开";
            error = !ok;
        } else if ("open".equals(name)) {
            String pkg = args.optString("package", "");
            if (phoneBlocked(appContext, pkg)) {
                text = "这个应用在敏感名单里，XiCore 不打开（可以在生活助手页的『敏感 App 黑名单』里调整）";
                error = true;
            } else {
                String r = XiaoxiAccessibilityService.openApp(appContext, pkg);
                text = r;
                error = !r.startsWith("已打开");
            }
        } else {
            text = "未知手机工具：" + name;
            error = true;
        }
        } catch (Exception e) {
            text = "手机工具出错：" + e.getClass().getSimpleName();
            error = true;
        }
        JSONObject result = new JSONObject();
        JSONArray content = new JSONArray();
        JSONObject item = new JSONObject();
        item.put("type", "text");
        item.put("text", text);
        content.put(item);
        result.put("content", content);
        result.put("isError", error);
        indicatorDone(error, gen);
        return result;
    }
}
