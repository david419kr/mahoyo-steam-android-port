package org.mahoyo.port;

import android.app.Activity;
import android.app.AlertDialog;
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
        if ((!startup && !manual) || !owner.hasWindowFocus() || owner.isFinishing()) return;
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
