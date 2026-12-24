package org.mahoyo.port;

import android.app.Activity;
import android.app.AlertDialog;
import android.app.Dialog;
import android.graphics.Color;
import android.graphics.drawable.ColorDrawable;
import android.graphics.drawable.GradientDrawable;
import android.view.Gravity;
import android.view.Window;
import static android.view.ViewGroup.LayoutParams.MATCH_PARENT;
import static android.view.ViewGroup.LayoutParams.WRAP_CONTENT;
import android.widget.Button;
import android.widget.ProgressBar;
import android.content.Context;
import android.content.SharedPreferences;
import android.widget.CheckBox;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;

/** The user's choice is independent of whether a Steam session is available. */
final class SteamCloudUi {
    static final int SETTINGS = 8203;
    private boolean startup = true;
    private boolean manual;
    private AlertDialog offer;
    private Dialog progress;

    void background() { if (progress == null) startup = true; }

    static Button syncButton(MainActivity owner, boolean compact) {
        float density = owner.getResources().getDisplayMetrics().density;
        int pad = Math.round(10 * density);
        Button button = new Button(owner);
        String label = UiText.key(owner, "cloud_sync_now");
        button.setContentDescription(UiText.key(owner, "cloud_title") + " · " + label);
        button.setTooltipText(label);
        button.setAllCaps(false);
        button.setTextSize(13);
        button.setTextColor(0xffeaf2ff);
        button.setStateListAnimator(null);
        button.setMinimumWidth(0);
        button.setMinWidth(0);
        button.setPadding(pad, 0, pad, 0);
        button.setGravity(Gravity.CENTER);
        GradientDrawable bg = new GradientDrawable();
        bg.setColor(0xeb203c59);
        bg.setCornerRadius(8 * density);
        button.setBackground(new android.graphics.drawable.RippleDrawable(
                android.content.res.ColorStateList.valueOf(0x40ffffff), bg, null));
        IconDrawable icon = new IconDrawable("sync");
        icon.setBounds(0, 0, Math.round(22*density), Math.round(22*density));
        button.setCompoundDrawables(icon, null, null, null);
        if (!compact) {
            button.setText(label);
            button.setCompoundDrawablePadding(Math.round(6 * density));
        }
        button.setOnClickListener(v -> SteamCloudSync.request(owner, true));
        return button;
    }

    boolean busy() { return progress != null; }

    // Manual checks show this immediately. Automatic checks show it only when applying changes.
    void showProgress(MainActivity owner) {
        if (busy()) return;
        Dialog dialog = new Dialog(owner);
        dialog.requestWindowFeature(Window.FEATURE_NO_TITLE);
        dialog.setCancelable(false);
        LinearLayout box = new LinearLayout(owner);
        box.setOrientation(LinearLayout.VERTICAL);
        box.setGravity(Gravity.CENTER);
        int pad = Math.round(20 * owner.getResources().getDisplayMetrics().density);
        box.setPadding(pad, pad, pad, pad);
        ProgressBar spinner = new ProgressBar(owner);
        spinner.setIndeterminateTintList(android.content.res.ColorStateList.valueOf(0xffbbddff));
        box.addView(spinner, new LinearLayout.LayoutParams(2 * pad, 2 * pad));
        TextView label = new TextView(owner);
        label.setText(UiText.key(owner, "save_sync_busy"));
        label.setGravity(Gravity.CENTER);
        label.setTextSize(18);
        label.setTextColor(Color.WHITE);
        label.setPadding(0, pad / 2, 0, 0);
        // Measure the translation against the window, independently of the 40dp spinner.
        box.addView(label, new LinearLayout.LayoutParams(WRAP_CONTENT, WRAP_CONTENT));
        dialog.setContentView(box, new android.view.ViewGroup.LayoutParams(MATCH_PARENT, WRAP_CONTENT));
        Window window = dialog.getWindow();
        window.setBackgroundDrawable(new ColorDrawable(Color.TRANSPARENT));
        window.setDimAmount(.65f);
        window.getDecorView().setSystemUiVisibility(owner.getWindow().getDecorView().getSystemUiVisibility());
        progress = dialog;
        dialog.show();
        window.setLayout(MATCH_PARENT, WRAP_CONTENT);
    }

    void hideProgress() {
        if (progress != null) progress.dismiss();
        progress = null;
    }

    private static SharedPreferences prefs(Context context) {
        return context.getSharedPreferences("steam-cloud-ui", Context.MODE_PRIVATE);
    }

    static boolean supported(Context context) {
        return "official".equals(GameLanguage.edition(context));
    }

    static boolean enabled(Context context) {
        return supported(context) && prefs(context).getBoolean("enabled", false);
    }

    static void disable(Context context) {
        prefs(context).edit().putBoolean("enabled", false).putBoolean("skipOffer", true).apply();
        SteamCloudSync.disable(context);
    }

    void requestOnReturn() { manual = true; }

    // Both the first snapshot and window focus can arrive first. Wait for both,
    // and don't start the transfer while Settings still owns the game pause.
    void ready(MainActivity owner) {
        if ((!startup && !manual) || busy() || !owner.cloudWindowReady() || owner.isFinishing()) return;
        boolean explicit = manual;
        startup = manual = false;
        if (!supported(owner)) return;
        if (enabled(owner)) {
            SteamCloudSync.request(owner, explicit);
        } else if (!prefs(owner).getBoolean("skipOffer", false)) {
            // A dialog's dismissal does not always produce a second activity focus event.
            offer = confirm(owner, true, () -> SteamCloudSync.request(owner, true));
        }
    }

    void close() {
        hideProgress();
        if (offer != null) offer.dismiss();
        offer = null;
    }

    static AlertDialog confirm(Activity activity, boolean startup, Runnable enable) {
        ScrollView scroll = new ScrollView(activity);
        LinearLayout body = new LinearLayout(activity);
        body.setOrientation(LinearLayout.VERTICAL);
        int padding = Math.round(24 * activity.getResources().getDisplayMetrics().density);
        body.setPadding(padding, padding / 3, padding, 0);
        scroll.addView(body);
        TextView message = new TextView(activity);
        message.setText(UiText.key(activity,"cloud_offer") + "\n\n" + UiText.key(activity,"cloud_experiment"));
        message.setTextSize(15);
        body.addView(message);
        CheckBox never = new CheckBox(activity);
        if (startup) {
            never.setText(UiText.key(activity,"help_hide"));
            body.addView(never);
        }
        Runnable decline = () -> {
            if (never.isChecked()) prefs(activity).edit().putBoolean("skipOffer", true).apply();
        };
        return new AlertDialog.Builder(activity)
                .setTitle(UiText.key(activity,"cloud_title"))
                .setView(scroll)
                .setPositiveButton(UiText.key(activity,"cloud_enable"), (dialog, which) -> {
                    prefs(activity).edit().putBoolean("enabled", true).apply();
                    enable.run();
                })
                .setNegativeButton(startup ? UiText.key(activity,"update_later") : UiText.text(activity,"キャンセル"),
                        (dialog, which) -> decline.run())
                .setOnCancelListener(dialog -> decline.run())
                .show();
    }
}
