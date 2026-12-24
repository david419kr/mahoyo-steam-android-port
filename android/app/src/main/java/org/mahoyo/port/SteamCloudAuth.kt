package org.mahoyo.port

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import org.json.JSONObject
import java.io.Closeable
import java.io.IOException
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** Isolated from the offline ownership record and all save transfer files. */
object SteamCloudAuth {
    const val LOGIN = 8204
    private const val ALIAS = "mahoyo-steam-cloud-v1"
    private const val KEYSTORE = "AndroidKeyStore"
    private const val CIPHER = "AES/GCM/NoPadding"
    private const val RECORD = "sealed"

    class LoginRequired : IOException("cloud_auth_required")
    class AccountMismatch : IOException("cloud_account_mismatch")
    class Connection internal constructor(private val session: SteamSession, val account: String,
                                          val transport: SteamCloudTransport) : Closeable {
        override fun close() = session.close()
    }

    @JvmStatic fun login(activity: Activity) {
        if (SteamCloudUi.enabled(activity) && !activity.isFinishing && !activity.isDestroyed)
            activity.startActivityForResult(Intent(activity, InstallActivity::class.java)
                .putExtra("steamCloud", true), LOGIN)
    }

    private fun prefs(context: Context) = context.getSharedPreferences(ALIAS, Context.MODE_PRIVATE)
    @JvmStatic fun hasLogin(context: Context) = SteamCloudUi.enabled(context) && prefs(context).contains(RECORD)

    internal fun checkAccount(context: Context, account: String) {
        val record = Installation(context).read()
        if (!SteamCloudUi.enabled(context) || !InstallationRecord.ready(record)) throw LoginRequired()
        if (account.isEmpty() || record.optString("steamId") != account) throw AccountMismatch()
    }

    private fun keyStore() = KeyStore.getInstance(KEYSTORE).apply { load(null) }
    private fun key() = keyStore().getKey(ALIAS, null) as? SecretKey

    @Synchronized internal fun remember(context: Context, account: String, name: String,
                                        refresh: String, clientId: Long) {
        checkAccount(context, account)
        require(clientId != 0L && name.isNotBlank() && refresh.isNotBlank())
        val secret = key() ?: KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, KEYSTORE).run {
            init(KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256).build())
            generateKey()
        }
        val cipher = Cipher.getInstance(CIPHER)
        cipher.init(Cipher.ENCRYPT_MODE, secret)
        check(cipher.iv.size == 12)
        val payload = JSONObject().put("account", account).put("name", name)
            .put("refresh", refresh).put("clientId", clientId).toString().toByteArray()
        val sealed = try { cipher.iv + cipher.doFinal(payload) } finally { payload.fill(0) }
        check(prefs(context).edit().putString(RECORD, Base64.encodeToString(sealed, Base64.NO_WRAP)).commit())
    }

    @JvmStatic fun clear(context: Context) {
        synchronized(this) {
            prefs(context).edit().remove(RECORD).apply()
            // A missing or invalidated key must never prevent the user from disabling sync.
            runCatching { keyStore().deleteEntry(ALIAS) }
        }
    }

    private fun read(sealed: String): JSONObject {
        try {
            val bytes = Base64.decode(sealed, Base64.NO_WRAP)
            val cipher = Cipher.getInstance(CIPHER)
            cipher.init(Cipher.DECRYPT_MODE, key() ?: throw LoginRequired(), GCMParameterSpec(128, bytes, 0, 12))
            val payload = cipher.doFinal(bytes, 12, bytes.size - 12)
            return try { JSONObject(String(payload, Charsets.UTF_8)) } finally { payload.fill(0) }
        } catch (_: Exception) {
            throw LoginRequired()
        }
    }

    /** Worker thread only. Failed network connections never discard a remembered login. */
    @JvmStatic @Throws(Exception::class) fun connect(context: Context): Connection {
        val sealed = prefs(context).getString(RECORD, null) ?: throw LoginRequired()
        val session = SteamSession(null, 0)
        try {
            val login = read(sealed)
            val account = login.getString("account")
            checkAccount(context, account)
            val transport = session.connectCloud(login.getString("name"), login.getString("refresh"),
                account, login.getLong("clientId"), SteamBuild.BUILD.toLong())
            checkAccount(context, account)
            if (prefs(context).getString(RECORD, null) != sealed) throw LoginRequired()
            return Connection(session, account, transport)
        } catch (error: Throwable) {
            session.close()
            if (error is LoginRequired || error is AccountMismatch) synchronized(this) {
                if (prefs(context).getString(RECORD, null) == sealed) clear(context)
            }
            throw error
        }
    }
}
