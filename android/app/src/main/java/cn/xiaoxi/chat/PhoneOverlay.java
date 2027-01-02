package cn.xiaoxi.chat;

import android.animation.ValueAnimator;
import android.content.Context;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.PixelFormat;
import android.graphics.RectF;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.provider.Settings;
import android.view.Gravity;
import android.view.MotionEvent;
import android.view.View;
import android.view.ViewConfiguration;
import android.view.ViewGroup;
import android.view.WindowManager;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.TextView;

import java.io.InputStream;

/**
 * 手机操控悬浮窗，四态对齐成品图 C3：
 * 展开（正在干活：头像进度环 + 进度条 + 红色停止）、迷你（点头像展开、
 * 可拖动贴边吸附、长按关闭）、完成（青色对勾）、已停止（重新开始）。
 *
 * 进度没有真实百分比来源（桥只知道当前一步），所以进度环/进度条是
 * 不定式动画，不编一个假的 62%。
 * 停止/重新开始经 Listener 回到 PhoneBridge 真生效，不是只藏窗。
 */
final class PhoneOverlay {
    interface Listener {
        void onStop();
        void onRestart();
        /** 已停止卡被用户关掉：桥清掉停止标记，不挡下一轮。 */
        void onStoppedDismissed();
    }

    private enum State { RUNNING, DONE, STOPPED }

    private static final Handler H = new Handler(Looper.getMainLooper());
    private static WindowManager wm;
    private static DragRoot root;
    private static WindowManager.LayoutParams params;
    private static State state = State.RUNNING;
    private static boolean mini = false;
    private static String subtitle = "";
    private static Listener listener;
    private static Bitmap avatarBitmap;
    private static boolean avatarTried = false;
    private static Runnable autoHide;
    // 用户主动关了小窗：这轮剩下的步骤不再自己冒出来，完成态也不弹
    private static boolean dismissed = false;
    private static ValueAnimator snapAnimator;

    // 成品图配色：深蓝黑毛玻璃卡 + 青色强调 + 红色停止
    private static final int TEAL = 0xFF14C8A8;
    private static final int RED = 0xFFFF4B4B;
    private static final int GREEN_DOT = 0xFF35D07F;
    private static final int TEXT_MAIN = 0xFFFFFFFF;
    private static final int TEXT_SUB = 0xFFAEB8C6;

    private PhoneOverlay() {}

    static boolean canShow(Context c) {
        return Build.VERSION.SDK_INT < 23 || Settings.canDrawOverlays(c);
    }

    static void setListener(Listener l) { listener = l; }

    static void showRunning(Context c, String stepSubtitle) {
        H.post(() -> {
            state = State.RUNNING;
            subtitle = stepSubtitle == null ? "" : stepSubtitle;
            cancelAutoHide();
            if (!dismissed) render(c);
        });
    }

    static void showDone(Context c, String doneSubtitle, long autoHideMs) {
        H.post(() -> {
            if (dismissed) { dismissed = false; return; }
            state = State.DONE;
            mini = false;
            subtitle = doneSubtitle == null ? "" : doneSubtitle;
            render(c);
            scheduleAutoHide(autoHideMs);
        });
    }

    static void showStopped(Context c, String stoppedSubtitle) {
        H.post(() -> {
            dismissed = false;
            state = State.STOPPED;
            mini = false;
            subtitle = stoppedSubtitle == null ? "" : stoppedSubtitle;
            cancelAutoHide();
            render(c);
        });
    }

    static void hide() {
        H.post(() -> {
            hideNow();
            dismissed = false;
        });
    }

    private static void hideNow() {
        cancelAutoHide();
        if (snapAnimator != null) { snapAnimator.cancel(); snapAnimator = null; }
        try {
            if (root != null && wm != null) wm.removeView(root);
        } catch (Exception ignored) {}
        root = null;
        params = null;
        mini = false;
    }

    /** 用户点 ✕ / 长按关闭：这轮不再冒出来；关的是已停止卡还要通知桥。 */
    private static void userClose() {
        H.post(() -> {
            boolean wasStopped = state == State.STOPPED;
            hideNow();
            dismissed = true;
            if (wasStopped && listener != null) listener.onStoppedDismissed();
        });
    }

    private static void scheduleAutoHide(long ms) {
        cancelAutoHide();
        if (ms <= 0) return;
        autoHide = PhoneOverlay::hide;
        H.postDelayed(autoHide, ms);
    }

    private static void cancelAutoHide() {
        if (autoHide != null) { H.removeCallbacks(autoHide); autoHide = null; }
    }

    // ---------- 渲染 ----------

    private static void render(Context c) {
        try {
            Context app = c.getApplicationContext();
            if (wm == null) {
                wm = (WindowManager) app.getSystemService(Context.WINDOW_SERVICE);
            }
            if (wm == null) return;
            int screenW = app.getResources().getDisplayMetrics().widthPixels;
            int expandedW = Math.min((int) (screenW * 0.92f), dp(app, 420));
            int width = mini ? dp(app, 76) : expandedW;

            View content = mini ? buildMini(app) : buildExpanded(app);
            if (root == null) {
                root = new DragRoot(app);
                int type = Build.VERSION.SDK_INT >= 26
                        ? WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
                        : WindowManager.LayoutParams.TYPE_PHONE;
                params = new WindowManager.LayoutParams(
                        width, ViewGroup.LayoutParams.WRAP_CONTENT, type,
                        WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE,
                        PixelFormat.TRANSLUCENT);
                params.gravity = Gravity.TOP | Gravity.START;
                params.x = Math.max(0, (screenW - width) / 2);
                params.y = dp(app, 56);
                root.addView(content);
                wm.addView(root, params);
            } else {
                // 展开/迷你切换时保持中心位置不跳
                int oldW = params.width;
                params.width = width;
                params.x = clampX(app, params.x + (oldW - width) / 2, width);
                root.removeAllViews();
                root.addView(content);
                wm.updateViewLayout(root, params);
            }
        } catch (Exception ignored) {
            // 悬浮窗权限被收回等情况：清掉残留，别让下次 show 拿着坏 view
            root = null;
            params = null;
        }
    }

    private static View buildExpanded(Context c) {
        LinearLayout card = new LinearLayout(c);
        card.setOrientation(LinearLayout.VERTICAL);
        card.setBackground(cardBackground(c, 28));
        card.setElevation(dp(c, 16));
        card.setPadding(dp(c, 18), dp(c, 8), dp(c, 18), dp(c, 18));

        // 顶部：居中拖动把手 + 右上角关闭（只关小窗，不停止操作）
        FrameLayout header = new FrameLayout(c);
        View handle = new View(c);
        GradientDrawable handleBg = new GradientDrawable();
        handleBg.setColor(0xFF8A94A6);
        handleBg.setCornerRadius(dp(c, 3));
        handle.setBackground(handleBg);
        FrameLayout.LayoutParams handleLp = new FrameLayout.LayoutParams(dp(c, 44), dp(c, 5));
        handleLp.gravity = Gravity.CENTER;
        header.addView(handle, handleLp);
        TextView close = new TextView(c);
        close.setText("✕");
        close.setTextColor(0xFF9AA5B5);
        close.setTextSize(16);
        close.setGravity(Gravity.CENTER);
        close.setContentDescription("关闭小窗（不停止操作）");
        close.setOnClickListener(v -> userClose());
        FrameLayout.LayoutParams closeLp = new FrameLayout.LayoutParams(dp(c, 40), dp(c, 32));
        closeLp.gravity = Gravity.END | Gravity.CENTER_VERTICAL;
        header.addView(close, closeLp);
        card.addView(header, new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, dp(c, 32)));

        LinearLayout row = new LinearLayout(c);
        row.setOrientation(LinearLayout.HORIZONTAL);
        row.setGravity(Gravity.CENTER_VERTICAL);

        AvatarView avatar = new AvatarView(c, state == State.RUNNING);
        if (state == State.RUNNING) {
            // 点头像缩成迷你态（迷你态再点头像展开）
            avatar.setContentDescription("缩成小窗");
            avatar.setOnClickListener(v -> {
                mini = true;
                render(c);
            });
        }
        row.addView(avatar, new LinearLayout.LayoutParams(dp(c, 68), dp(c, 68)));

        LinearLayout texts = new LinearLayout(c);
        texts.setOrientation(LinearLayout.VERTICAL);
        texts.setPadding(dp(c, 14), 0, dp(c, 12), 0);

        if (state == State.RUNNING) {
            LinearLayout titleRow = new LinearLayout(c);
            titleRow.setOrientation(LinearLayout.HORIZONTAL);
            titleRow.setGravity(Gravity.CENTER_VERTICAL);
            titleRow.addView(text(c, "汐", 20, TEXT_MAIN, true));
            View dot = new View(c);
            GradientDrawable dotBg = new GradientDrawable();
            dotBg.setShape(GradientDrawable.OVAL);
            dotBg.setColor(GREEN_DOT);
            dot.setBackground(dotBg);
            LinearLayout.LayoutParams dotLp = new LinearLayout.LayoutParams(dp(c, 9), dp(c, 9));
            dotLp.leftMargin = dp(c, 10);
            dotLp.rightMargin = dp(c, 7);
            titleRow.addView(dot, dotLp);
            titleRow.addView(text(c, "正在操作手机", 15, TEXT_SUB, false));
            texts.addView(titleRow);
        } else {
            texts.addView(text(c, state == State.DONE ? "做完了" : "已停止",
                    22, TEXT_MAIN, true));
        }

        TextView sub = text(c, subtitle, 15, TEXT_SUB, false);
        sub.setMaxLines(2);
        LinearLayout.LayoutParams subLp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        subLp.topMargin = dp(c, 5);
        texts.addView(sub, subLp);

        if (state == State.RUNNING) {
            ProgressBarView bar = new ProgressBarView(c);
            LinearLayout.LayoutParams barLp = new LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT, dp(c, 6));
            barLp.topMargin = dp(c, 12);
            texts.addView(bar, barLp);
        }
        row.addView(texts, new LinearLayout.LayoutParams(
                0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));

        if (state == State.RUNNING) {
            row.addView(stopButton(c, dp(c, 58)),
                    new LinearLayout.LayoutParams(dp(c, 58), dp(c, 58)));
        } else if (state == State.DONE) {
            TextView check = new TextView(c);
            check.setText("✓");
            check.setTextColor(Color.WHITE);
            check.setTextSize(28);
            check.setTypeface(Typeface.DEFAULT_BOLD);
            check.setGravity(Gravity.CENTER);
            GradientDrawable checkBg = new GradientDrawable();
            checkBg.setShape(GradientDrawable.OVAL);
            checkBg.setColor(TEAL);
            check.setBackground(checkBg);
            check.setContentDescription("做完了");
            row.addView(check, new LinearLayout.LayoutParams(dp(c, 58), dp(c, 58)));
        } else {
            TextView restart = new TextView(c);
            restart.setText("重新开始");
            restart.setTextColor(TEXT_MAIN);
            restart.setTextSize(16);
            restart.setTypeface(Typeface.DEFAULT_BOLD);
            restart.setGravity(Gravity.CENTER);
            restart.setPadding(dp(c, 18), 0, dp(c, 18), 0);
            GradientDrawable restartBg = new GradientDrawable();
            restartBg.setColor(0xFF2A323F);
            restartBg.setCornerRadius(dp(c, 24));
            restartBg.setStroke(Math.max(1, dp(c, 1)), 0x33FFFFFF);
            restart.setBackground(restartBg);
            restart.setContentDescription("重新开始");
            restart.setOnClickListener(v -> {
                if (listener != null) listener.onRestart();
            });
            row.addView(restart, new LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.WRAP_CONTENT, dp(c, 48)));
        }

        card.addView(row);
        return card;
    }

    private static View buildMini(Context c) {
        FrameLayout card = new FrameLayout(c);
        card.setBackground(cardBackground(c, 24));
        card.setElevation(dp(c, 16));
        card.setContentDescription("点头像展开，长按关闭小窗");
        card.setOnClickListener(v -> {
            mini = false;
            render(c);
        });
        card.setOnLongClickListener(v -> {
            userClose();
            return true;
        });

        AvatarView avatar = new AvatarView(c, true);
        avatar.setContentDescription("展开");
        avatar.setOnClickListener(v -> {
            mini = false;
            render(c);
        });
        avatar.setOnLongClickListener(v -> {
            userClose();
            return true;
        });
        FrameLayout.LayoutParams avLp = new FrameLayout.LayoutParams(dp(c, 54), dp(c, 54));
        avLp.gravity = Gravity.CENTER;
        card.addView(avatar, avLp);

        // 右下角红色停止徽标：点它真停止，不只是展开
        FrameLayout badge = new FrameLayout(c);
        GradientDrawable badgeBg = new GradientDrawable();
        badgeBg.setShape(GradientDrawable.OVAL);
        badgeBg.setColor(RED);
        badgeBg.setStroke(Math.max(1, dp(c, 2)), 0xFF161C26);
        badge.setBackground(badgeBg);
        badge.setContentDescription("停止操作");
        badge.setOnClickListener(v -> {
            if (listener != null) listener.onStop();
        });
        View square = new View(c);
        GradientDrawable squareBg = new GradientDrawable();
        squareBg.setColor(Color.WHITE);
        squareBg.setCornerRadius(dp(c, 2));
        square.setBackground(squareBg);
        FrameLayout.LayoutParams sqLp = new FrameLayout.LayoutParams(dp(c, 9), dp(c, 9));
        sqLp.gravity = Gravity.CENTER;
        badge.addView(square, sqLp);
        FrameLayout.LayoutParams badgeLp = new FrameLayout.LayoutParams(dp(c, 26), dp(c, 26));
        badgeLp.gravity = Gravity.BOTTOM | Gravity.END;
        badgeLp.rightMargin = dp(c, 5);
        badgeLp.bottomMargin = dp(c, 5);
        card.addView(badge, badgeLp);

        card.setLayoutParams(new FrameLayout.LayoutParams(dp(c, 76), dp(c, 76)));
        return card;
    }

    /** 红色圆 + 白色方块的停止钮（成品图展开态右侧）。 */
    private static View stopButton(Context c, int sizePx) {
        FrameLayout btn = new FrameLayout(c);
        GradientDrawable bg = new GradientDrawable();
        bg.setShape(GradientDrawable.OVAL);
        bg.setColor(RED);
        btn.setBackground(bg);
        btn.setContentDescription("停止操作");
        btn.setOnClickListener(v -> {
            if (listener != null) listener.onStop();
        });
        View square = new View(c);
        GradientDrawable squareBg = new GradientDrawable();
        squareBg.setColor(Color.WHITE);
        squareBg.setCornerRadius(dp(c, 5));
        square.setBackground(squareBg);
        int sq = sizePx * 2 / 5;
        FrameLayout.LayoutParams sqLp = new FrameLayout.LayoutParams(sq, sq);
        sqLp.gravity = Gravity.CENTER;
        btn.addView(square, sqLp);
        return btn;
    }

    private static GradientDrawable cardBackground(Context c, int radiusDp) {
        GradientDrawable bg = new GradientDrawable(
                GradientDrawable.Orientation.TL_BR,
                new int[]{0xF0262E3B, 0xF0131822});
        bg.setCornerRadius(dp(c, radiusDp));
        bg.setStroke(Math.max(1, dp(c, 1)), 0x2EFFFFFF);
        return bg;
    }

    private static TextView text(Context c, String s, int sp, int color, boolean bold) {
        TextView t = new TextView(c);
        t.setText(s);
        t.setTextColor(color);
        t.setTextSize(sp);
        if (bold) t.setTypeface(Typeface.DEFAULT_BOLD);
        return t;
    }

    private static int dp(Context c, float v) {
        return Math.round(v * c.getResources().getDisplayMetrics().density);
    }

    private static int clampX(Context c, int x, int width) {
        int screenW = c.getResources().getDisplayMetrics().widthPixels;
        return Math.max(0, Math.min(x, Math.max(0, screenW - width)));
    }

    private static Bitmap loadAvatar(Context c) {
        if (!avatarTried) {
            avatarTried = true;
            // 汐的模板头像在 Flutter assets 里，原生经 AssetManager 读；
            // 读不到就回退渐变圆 +「汐」字，不拿假图冒充。
            try (InputStream in = c.getAssets().open("flutter_assets/assets/avatars/xi.webp")) {
                avatarBitmap = BitmapFactory.decodeStream(in);
            } catch (Exception ignored) {
                avatarBitmap = null;
            }
        }
        return avatarBitmap;
    }

    // ---------- 拖动根容器：点按透传给按钮，滑动才拦截拖窗 ----------

    private static final class DragRoot extends FrameLayout {
        private final int touchSlop;
        private float downRawX, downRawY;
        private int startX, startY;
        private boolean dragging;

        DragRoot(Context c) {
            super(c);
            touchSlop = ViewConfiguration.get(c).getScaledTouchSlop();
        }

        @Override
        public boolean onInterceptTouchEvent(MotionEvent e) {
            if (params == null) return false;
            switch (e.getActionMasked()) {
                case MotionEvent.ACTION_DOWN:
                    downRawX = e.getRawX();
                    downRawY = e.getRawY();
                    startX = params.x;
                    startY = params.y;
                    dragging = false;
                    if (snapAnimator != null) { snapAnimator.cancel(); snapAnimator = null; }
                    return false;
                case MotionEvent.ACTION_MOVE:
                    if (!dragging
                            && (Math.abs(e.getRawX() - downRawX) > touchSlop
                            || Math.abs(e.getRawY() - downRawY) > touchSlop)) {
                        dragging = true;
                        // 正在拖就别被完成态的自动隐藏抽走
                        cancelAutoHide();
                        return true;
                    }
                    return dragging;
                default:
                    return false;
            }
        }

        @Override
        public boolean onTouchEvent(MotionEvent e) {
            if (params == null || wm == null) return false;
            switch (e.getActionMasked()) {
                case MotionEvent.ACTION_MOVE:
                    if (!dragging) return false;
                    int screenH = getResources().getDisplayMetrics().heightPixels;
                    params.x = clampX(getContext(),
                            startX + (int) (e.getRawX() - downRawX), params.width);
                    params.y = Math.max(0, Math.min(
                            startY + (int) (e.getRawY() - downRawY),
                            Math.max(0, screenH - getHeight())));
                    try { wm.updateViewLayout(this, params); } catch (Exception ignored) {}
                    return true;
                case MotionEvent.ACTION_UP:
                case MotionEvent.ACTION_CANCEL:
                    if (dragging && mini) snapToEdge();
                    dragging = false;
                    return true;
                default:
                    return false;
            }
        }

        /** 迷你态松手贴边吸附（成品图「贴边自动吸附」）。 */
        private void snapToEdge() {
            if (params == null || wm == null) return;
            int screenW = getResources().getDisplayMetrics().widthPixels;
            int target = params.x + params.width / 2 < screenW / 2
                    ? dp(getContext(), 8)
                    : Math.max(0, screenW - params.width - dp(getContext(), 8));
            if (target == params.x) return;
            snapAnimator = ValueAnimator.ofInt(params.x, target);
            snapAnimator.setDuration(180);
            snapAnimator.addUpdateListener(a -> {
                if (params == null || root == null || wm == null) return;
                params.x = (Integer) a.getAnimatedValue();
                try { wm.updateViewLayout(root, params); } catch (Exception ignored) {}
            });
            snapAnimator.start();
        }
    }

    // ---------- 头像：圆形图 + 青色环；干活时环是不定式进度弧 ----------

    private static final class AvatarView extends View {
        private final boolean spinning;
        private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
        private float angle = -90f;
        private boolean attached = false;

        AvatarView(Context c, boolean spinning) {
            super(c);
            this.spinning = spinning;
        }

        @Override
        protected void onAttachedToWindow() {
            super.onAttachedToWindow();
            attached = true;
            if (spinning) postInvalidateDelayed(33);
        }

        @Override
        protected void onDetachedFromWindow() {
            attached = false;
            super.onDetachedFromWindow();
        }

        @Override
        protected void onDraw(Canvas canvas) {
            super.onDraw(canvas);
            float cx = getWidth() / 2f;
            float cy = getHeight() / 2f;
            float ringR = Math.min(cx, cy) - dp(getContext(), 2);
            float imgR = ringR - dp(getContext(), 4);

            Bitmap bmp = loadAvatar(getContext());
            if (bmp != null) {
                Path clip = new Path();
                clip.addCircle(cx, cy, imgR, Path.Direction.CW);
                canvas.save();
                canvas.clipPath(clip);
                // 居中裁方再缩放填满圆
                int side = Math.min(bmp.getWidth(), bmp.getHeight());
                int left = (bmp.getWidth() - side) / 2;
                int top = (bmp.getHeight() - side) / 2;
                canvas.drawBitmap(bmp,
                        new android.graphics.Rect(left, top, left + side, top + side),
                        new RectF(cx - imgR, cy - imgR, cx + imgR, cy + imgR),
                        paint);
                canvas.restore();
            } else {
                paint.setStyle(Paint.Style.FILL);
                paint.setColor(0xFF2E7FA8);
                canvas.drawCircle(cx, cy, imgR, paint);
                paint.setColor(Color.WHITE);
                paint.setTextAlign(Paint.Align.CENTER);
                paint.setTextSize(imgR * 0.9f);
                paint.setTypeface(Typeface.DEFAULT_BOLD);
                Paint.FontMetrics fm = paint.getFontMetrics();
                canvas.drawText("汐", cx, cy - (fm.ascent + fm.descent) / 2f, paint);
            }

            // 环：干活时是转动的不定式进度弧，完成/停止是完整细环
            paint.setStyle(Paint.Style.STROKE);
            paint.setStrokeCap(Paint.Cap.ROUND);
            paint.setStrokeWidth(dp(getContext(), 3));
            RectF ring = new RectF(cx - ringR, cy - ringR, cx + ringR, cy + ringR);
            if (spinning) {
                paint.setColor(0x33414C5E);
                canvas.drawArc(ring, 0, 360, false, paint);
                paint.setColor(TEAL);
                canvas.drawArc(ring, angle, 110, false, paint);
                if (attached) {
                    angle = (angle + 7f) % 360f;
                    postInvalidateDelayed(33);
                }
            } else {
                paint.setColor(state == State.DONE ? TEAL : 0xFF5A6B82);
                canvas.drawArc(ring, 0, 360, false, paint);
            }
        }
    }

    // ---------- 不定式进度条：青色段来回滑，不编百分比 ----------

    private static final class ProgressBarView extends View {
        private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
        private float phase = 0f;
        private boolean attached = false;

        ProgressBarView(Context c) { super(c); }

        @Override
        protected void onAttachedToWindow() {
            super.onAttachedToWindow();
            attached = true;
            postInvalidateDelayed(33);
        }

        @Override
        protected void onDetachedFromWindow() {
            attached = false;
            super.onDetachedFromWindow();
        }

        @Override
        protected void onDraw(Canvas canvas) {
            super.onDraw(canvas);
            float w = getWidth();
            float h = getHeight();
            float r = h / 2f;
            paint.setStyle(Paint.Style.FILL);
            paint.setColor(0xFF3A4454);
            canvas.drawRoundRect(new RectF(0, 0, w, h), r, r, paint);
            float segW = w * 0.42f;
            float x = -segW + phase * (w + segW);
            paint.setColor(TEAL);
            canvas.save();
            Path clip = new Path();
            clip.addRoundRect(new RectF(0, 0, w, h), r, r, Path.Direction.CW);
            canvas.clipPath(clip);
            canvas.drawRoundRect(new RectF(x, 0, x + segW, h), r, r, paint);
            canvas.restore();
            if (attached) {
                phase = (phase + 0.012f) % 1f;
                postInvalidateDelayed(33);
            }
        }
    }
}
