import Toybox.Lang;
import Toybox.Math;
import Toybox.Application.Storage;
import Toybox.Application.Properties;
import Toybox.System;

class UserManager {
    // Identifiant joueur : renvoie exclusivement le login/username du compte appairé
    static function getUserId() as String {
        var paired = getPairedUserId();
        if (paired != null && paired.length() > 0) {
            return paired;
        }
        try {
            var propLogin = Properties.getValue("userLogin");
            if (propLogin != null && propLogin instanceof String && (propLogin as String).length() > 0) {
                return propLogin as String;
            }
        } catch (ex) {
        }
        var stored = Storage.getValue("userLogin");
        if (stored != null && stored instanceof String && (stored as String).length() > 0) {
            return stored as String;
        }
        var guestPseudo = Storage.getValue("guestPseudo");
        if (guestPseudo != null && guestPseudo instanceof String && (guestPseudo as String).length() > 0) {
            return guestPseudo as String;
        }
        return I18n.getText("DEFAULT_ROWER_42");
    }

    static function isGuestSession() as Boolean {
        var isGuestFlag = Storage.getValue("isGuestPaired");
        if (isGuestFlag != null && isGuestFlag instanceof Boolean && (isGuestFlag as Boolean) == true) {
            return true;
        }
        if (!isPaired()) {
            return true;
        }
        var uid = getPairedUserId();
        if (uid != null && (uid as String).find("guest_") == 0) {
            return true;
        }
        return false;
    }

    static function setGuestPaired(isGuest as Boolean) as Void {
        Storage.setValue("isGuestPaired", isGuest);
    }

    static function setGuestPseudo(pseudo as String) as Void {
        Storage.setValue("guestPseudo", pseudo);
        Storage.setValue("userLogin", pseudo);
    }

    static function getDisplayPseudo() as String {
        if (isGuestSession()) {
            var gp = Storage.getValue("guestPseudo");
            if (gp != null && gp instanceof String && (gp as String).length() > 0) {
                return gp as String;
            }
            var ul = Storage.getValue("userLogin");
            if (ul != null && ul instanceof String && (ul as String).length() > 0 && (ul as String).find("guest_") != 0) {
                return ul as String;
            }
        }
        return getUserId();
    }

    static function getActiveProfileLabel() as String {
        var displayName = getDisplayPseudo();
        if (isPaired() && !isGuestSession()) {
            return I18n.getText("PLAYER_LABEL") + " " + displayName + " (" + I18n.getText("PROFILE_WEB_ACCOUNT") + ")";
        }
        return I18n.getText("PLAYER_LABEL") + " " + displayName + " (" + I18n.getText("PROFILE_GUEST_TAG") + ")";
    }

    // Identifiant matériel unique de la montre pour l'appairage sécurisé
    static function getDeviceId() as String {
        var devId = Storage.getValue("deviceId");
        if (devId != null && devId instanceof String && (devId as String).length() > 0) {
            return devId as String;
        }
        try {
            var settings = System.getDeviceSettings();
            if (settings has :uniqueIdentifier && settings.uniqueIdentifier != null) {
                devId = settings.uniqueIdentifier as String;
                Storage.setValue("deviceId", devId);
                return devId as String;
            }
        } catch (ex) {
        }
        var newDevId = "garmin_" + (System.getTimer() % 100000);
        Storage.setValue("deviceId", newDevId);
        return newDevId;
    }

    // Jeton cryptographique persistant UUID v4 (deviceToken)
    static function getDeviceToken() as String? {
        var token = Storage.getValue("deviceToken");
        if (token != null && token instanceof String && (token as String).length() > 0) {
            return token as String;
        }
        return null;
    }

    static function setDeviceToken(token as String) as Void {
        Storage.setValue("deviceToken", token);
    }

    static function deleteDeviceToken() as Void {
        Storage.deleteValue("deviceToken");
    }

    static function isPaired() as Boolean {
        var t = getDeviceToken();
        return t != null && t.length() > 0;
    }

    static function getPairedUserId() as String? {
        var uid = Storage.getValue("pairedUserId");
        if (uid != null && uid instanceof String && (uid as String).length() > 0) {
            return uid as String;
        }
        return null;
    }

    static function setPairedUserId(userId as String) as Void {
        Storage.setValue("pairedUserId", userId);
    }

    static function clearPairing() as Void {
        Storage.deleteValue("deviceToken");
        Storage.deleteValue("pairedUserId");
        Storage.deleteValue("isGuestPaired");
    }

    // Persistent rower connection mode choice: null (ask), "ble" (connected rower), or "wrist" (watch estimation)
    static function getSavedRowerMode() as String? {
        var mode = Storage.getValue("rowerModeChoice");
        if (mode != null && mode instanceof String) {
            var m = mode as String;
            if (m.equals("ble") || m.equals("wrist")) {
                return m;
            }
        }
        return null;
    }

    static function saveRowerMode(mode as String) as Void {
        if (mode.equals("ble") || mode.equals("wrist")) {
            Storage.setValue("rowerModeChoice", mode);
        }
    }

    static function clearSavedRowerMode() as Void {
        Storage.deleteValue("rowerModeChoice");
    }

    // Persistent per-user wrist power calibration gain (Shadow BLE auto-cal & cubic distance cal)
    static const WRIST_GAIN_MIN = 0.70f;
    static const WRIST_GAIN_MAX = 1.35f;

    static function getWristUserPowerGain() as Float {
        var v = Storage.getValue("wristUserPowerGain");
        if (v != null && (v instanceof Float || v instanceof Number)) {
            var f = v.toFloat();
            if (f >= WRIST_GAIN_MIN && f <= WRIST_GAIN_MAX) {
                return f;
            }
        }
        return 1.0f;
    }

    static function setWristUserPowerGain(gain as Float) as Void {
        var g = gain;
        if (g < WRIST_GAIN_MIN) { g = WRIST_GAIN_MIN; }
        if (g > WRIST_GAIN_MAX) { g = WRIST_GAIN_MAX; }
        Storage.setValue("wristUserPowerGain", g);
    }

    static function resetWristCalibration() as Void {
        Storage.deleteValue("wristUserPowerGain");
        Storage.deleteValue("wristLastSettingGainPct");
    }

    //! Applies the Garmin Connect "wristPowerGainPct" setting (70..135%) only when
    //! changed by the user, so Shadow BLE / post-session auto-calibration is preserved.
    static function applyWristPowerGainSettingIfChanged() as Void {
        try {
            var raw = Properties.getValue("wristPowerGainPct");
            if (raw == null || !(raw instanceof Number || raw instanceof Float)) {
                return;
            }
            var pct = raw.toNumber();
            if (pct < 70) { pct = 70; }
            if (pct > 135) { pct = 135; }
            var last = Storage.getValue("wristLastSettingGainPct");
            var lastPct = (last != null && last instanceof Number) ? (last as Number) : 100;
            if (pct != lastPct) {
                setWristUserPowerGain(pct.toFloat() / 100.0f);
                Storage.setValue("wristLastSettingGainPct", pct);
            }
        } catch (ex) {
        }
    }

    // Alias for explicit user login display
    static function getUserLogin() as String {
        return getUserId();
    }

    // Get watch device model string
    static function getWatchModel() as String {
        var model = "Garmin Watch";
        try {
            var settings = System.getDeviceSettings();
            if (settings has :partNumber && settings.partNumber != null) {
                model = "Garmin " + settings.partNumber;
            }
        } catch (ex) {
        }
        return model;
    }
}

