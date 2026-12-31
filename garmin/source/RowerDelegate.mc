import Toybox.WatchUi;
import Toybox.Lang;
import Toybox.System;

class RowerDelegate extends WatchUi.BehaviorDelegate {

    private var _bleDelegate as BleDelegate;
    private var _view as RowerView;
    private var _pairingPickerDelegate as UnifiedCodePickerDelegate;
    private var _roomPinPickerDelegate as UnifiedCodePickerDelegate;
    private var _pseudoPickerDelegate as UnifiedCodePickerDelegate;

    public function initialize(bleDelegate as BleDelegate, view as RowerView) {
        BehaviorDelegate.initialize();
        _bleDelegate = bleDelegate;
        _view = view;
        _view.setPairingCompletedCallback(method(:onPairingCodeCompleted));
        _view.setRoomPinCompletedCallback(method(:onRoomPinCompleted));
        _view.setPseudoCompletedCallback(method(:onPseudoCompleted));
        _view.getPairingPicker().setCancelCallback(method(:onPickerCancelled));
        _view.getRoomPinPicker().setCancelCallback(method(:onPickerCancelled));
        _view.getPseudoPicker().setCancelCallback(method(:onPseudoPickerCancelled));
        _pairingPickerDelegate = new UnifiedCodePickerDelegate(_view.getPairingPicker());
        _roomPinPickerDelegate = new UnifiedCodePickerDelegate(_view.getRoomPinPicker());
        _pseudoPickerDelegate = new UnifiedCodePickerDelegate(_view.getPseudoPicker());
    }

    public function onPairingCodeCompleted(code as String) as Void {
        _bleDelegate.lockAutonomousMode1();
        _bleDelegate.submitPairingCode(code);
    }

    public function onRoomPinCompleted(pin as String) as Void {
        _bleDelegate.lockAutonomousMode1();
        _bleDelegate.submitPinCode(pin);
    }

    private function trimTrailingSpaces(s as String) as String {
        var len = s.length();
        while (len > 0 && s.substring(len - 1, len).equals(" ")) {
            len--;
        }
        if (len == 0) {
            return I18n.getText("DEFAULT_ROWER_NAME");
        }
        return s.substring(0, len);
    }

    public function onPseudoCompleted(pseudo as String) as Void {
        var trimmed = trimTrailingSpaces(pseudo);
        UserManager.setGuestPseudo(trimmed);
        if (UserManager.isPaired()) {
            UserManager.setPairedUserId(trimmed);
        }
        _view.showSuccess(I18n.getText("PROFILE_PSEUDO_SAVED") + trimmed, 2);
        _view.setAppState(RowerView.STATE_SUBMENU_MORE);
    }

    public function onPseudoPickerCancelled() as Void {
        _view.setAppState(RowerView.STATE_SUBMENU_MORE);
    }

    public function onPickerCancelled() as Void {
        _view.setAppState(RowerView.STATE_MENU);
    }

    private function confirmRowerModeChoice() as Void {
        var chosen = (_view.getChoiceMenuIndex() == 0) ? "ble" : "wrist";
        _view.setPendingRowerMode(chosen);
        _view.setAppState(RowerView.STATE_REMEMBER_CHOICE);
    }

    private function confirmRememberChoice() as Void {
        var mode = _view.getPendingRowerMode();
        if (_view.getChoiceMenuIndex() == 0) {
            UserManager.saveRowerMode(mode);
        } else {
            UserManager.clearSavedRowerMode();
        }
        if (mode.equals("wrist")) {
            _bleDelegate.activateWristMode();
        } else {
            _bleDelegate.activateBleMode();
        }
        _view.setAppState(RowerView.STATE_MENU);
    }

    private function proceedFromWelcome() as Void {
        // Double mode automatique sans menu manuel bloquant :
        // Si Mode 2 (Récepteur FTMS Flutter) est déjà connecté, ouvrir directement l'écran récepteur ;
        // sinon entrer directement dans le menu principal (Mode 1 prêt + scan silencieux Flutter en fond).
        if (_bleDelegate.isFlutterFtmsReceiverMode()) {
            if (_bleDelegate.isSessionActive()) {
                _view.setAppState(RowerView.STATE_RACING);
            } else {
                _view.setAppState(RowerView.STATE_FLUTTER_FTMS_WAIT);
            }
            return;
        }
        var savedMode = UserManager.getSavedRowerMode();
        if (savedMode != null && savedMode.equals("ble")) {
            _bleDelegate.activateBleMode();
        }
        _view.setAppState(RowerView.STATE_MENU);
    }

    // Section 5.1 : Neutralisation formelle du bouton START / STOP / ENTER durant l'attente et les 15s de compte à rebours
    public function onKey(keyEvent as WatchUi.KeyEvent) as Boolean {
        var key = keyEvent.getKey();
        var state = _view.getAppState();
        if (state == RowerView.STATE_WELCOME) {
            if (key == WatchUi.KEY_ENTER || key == WatchUi.KEY_START) {
                proceedFromWelcome();
                return true;
            }
        }
        if (state == RowerView.STATE_LOBBY ||
            state == RowerView.STATE_WAITING_START ||
            state == RowerView.STATE_COUNTDOWN_5S) {
            if (key == WatchUi.KEY_ENTER || key == WatchUi.KEY_START) {
                // Neutralisé jusqu'à T=0 : le départ est piloté exclusivement par le serveur
                return true;
            }
        }
        return BehaviorDelegate.onKey(keyEvent);
    }

    // Handles START / SELECT button
    public function onSelect() as Boolean {
        var state = _view.getAppState();

        if (state == RowerView.STATE_WELCOME) {
            proceedFromWelcome();
            return true;
        } else if (state == RowerView.STATE_ROWER_MODE_CHOICE) {
            confirmRowerModeChoice();
            return true;
        } else if (state == RowerView.STATE_REMEMBER_CHOICE) {
            confirmRememberChoice();
            return true;
        } else if (state == RowerView.STATE_FLUTTER_FTMS_WAIT) {
            _bleDelegate.exitFlutterFtmsReceiverToMenu();
            return true;
        } else if (state == RowerView.STATE_SCANNING) {
            if (_bleDelegate.getModel().isConnected()) {
                _view.setAppState(RowerView.STATE_MENU);
            } else {
                _bleDelegate.startScan();
            }
            return true;
        } else if (state == RowerView.STATE_MENU) {
            var menuIdx = _view.getMainMenuIndex();
            if (menuIdx == 0) {
                // 1. Course Publique -> Verrouille Mode 1 (Autonome/Poignet) si auto-détection en cours
                _bleDelegate.lockAutonomousMode1();
                _view.setRaceMode("race");
                if (UserManager.isPaired()) {
                    _bleDelegate.joinNextRaceWaiting();
                } else {
                    _view.resetPairingDigits();
                    _view.setAppState(RowerView.STATE_PAIRING_INPUT);
                }
            } else if (menuIdx == 1) {
                // 2. Entrer un code PIN -> Verrouille immédiatement le Mode 1 (Autonome/Poignet)
                _bleDelegate.lockAutonomousMode1();
                _view.resetRoomPinDigits();
                _view.setAppState(RowerView.STATE_PIN_INPUT);
            } else if (menuIdx == 2) {
                // 3. Ramer off-line -> Verrouille Mode 1 (Autonome/Poignet)
                _bleDelegate.lockAutonomousMode1();
                _bleDelegate.startSoloSession();
            } else if (menuIdx == 3) {
                // 4. Autres choix -> Sous-menu (Kayak, Ecrans de donnees, Historique, Mode rameur)
                _view.setAppState(RowerView.STATE_SUBMENU_MORE);
            }
            return true;
        } else if (state == RowerView.STATE_FLUTTER_FTMS_WAIT) {
            // Mode 2 : démarrage manuel d'une séance .fit libre si l'utilisateur appuie sur START
            _bleDelegate.startManualFlutterFtmsRecording();
            return true;
        } else if (state == RowerView.STATE_SUBMENU_MORE) {
            var subIdx = _view.getSubMenuIndex();
            if (subIdx == 0) {
                // 1. Mon Profil & Identifiant / Kayak (statut appairage, pseudo invite, reinitialisation)
                _view.resetPairingStatusMenu();
                _view.setAppState(RowerView.STATE_PAIRING_STATUS);
            } else if (subIdx == 1) {
                // 2. Configuration des écrans de données
                openDataScreenConfig();
            } else if (subIdx == 2) {
                // 3. Historique local (G9)
                _view.setAppState(RowerView.STATE_HISTORY);
            } else if (subIdx == 3) {
                // 4. Annuler choix memorise / changer mode rameur (BLE vs Montre)
                UserManager.clearSavedRowerMode();
                _view.setAppState(RowerView.STATE_ROWER_MODE_CHOICE);
            } else if (subIdx == 4) {
                // 5. Changer la langue (Auto -> FR -> EN -> DE -> ES -> IT -> PT -> NL)
                I18n.cycleLanguageMode();
                _view.showSuccess(I18n.getText("LANG_SAVED_PREFIX") + I18n.getLanguageModeLabel(), 2);
                WatchUi.requestUpdate();
            }
            return true;
        } else if (state == RowerView.STATE_PAIRING_INPUT) {
            return _pairingPickerDelegate.onSelect();
        } else if (state == RowerView.STATE_PSEUDO_INPUT) {
            return _pseudoPickerDelegate.onSelect();
        } else if (state == RowerView.STATE_PAIRING_STATUS) {
            var pStatusIdx = _view.getPairingStatusMenuIndex();
            if (pStatusIdx == 0) {
                // Modifier le pseudo sur la montre (espace proposé)
                _view.resetPseudoDigits();
                _view.setAppState(RowerView.STATE_PSEUDO_INPUT);
            } else if (pStatusIdx == 1) {
                // Réinitialiser / Dissocier
                _bleDelegate.requestResetPairing();
            } else {
                _view.setAppState(RowerView.STATE_MENU);
            }
            return true;
        } else if (state == RowerView.STATE_PAIRING_RESULT) {
            if (UserManager.isPaired()) {
                _view.setAppState(RowerView.STATE_MENU);
                if (!_bleDelegate.isWristMode() && !_bleDelegate.getModel().isConnected()) {
                    _bleDelegate.startScan();
                }
            } else {
                _view.resetPairingDigits();
                _view.setAppState(RowerView.STATE_PAIRING_INPUT);
            }
            return true;
        } else if (state == RowerView.STATE_PIN_INPUT) {
            return _roomPinPickerDelegate.onSelect();
        } else if (state == RowerView.STATE_PRIVATE_ROOM_PROMPT) {
            if (_view.getChoiceMenuIndex() == 0) {
                _bleDelegate.joinDetectedPrivateRoom();
            } else {
                _bleDelegate.dismissDetectedPrivateRoom();
                _view.resetRoomPinDigits();
                _view.setAppState(RowerView.STATE_PIN_INPUT);
            }
            return true;
        } else if (state == RowerView.STATE_PRIVATE_PAIRING_REQUIRED) {
            if (_view.getChoiceMenuIndex() == 0) {
                _view.resetPairingDigits();
                _view.setAppState(RowerView.STATE_PAIRING_INPUT);
            } else {
                _view.resetRoomPinDigits();
                _view.setAppState(RowerView.STATE_PIN_INPUT);
            }
            return true;
        } else if (state == RowerView.STATE_LOBBY || state == RowerView.STATE_WAITING_START) {
            // Section 5.1 : Neutralisation formelle du bouton START durant l'attente et les 15s de compte à rebours
            return true;
        } else if (state == RowerView.STATE_LATE_CHOICE) {
            if (_view.getChoiceMenuIndex() == 0) {
                _bleDelegate.joinRaceLate();
            } else {
                _bleDelegate.waitNextRaceSlot();
            }
            return true;
        } else if (state == RowerView.STATE_COUNTDOWN_5S) {
            return true;
        } else if (state == RowerView.STATE_RACING || state == RowerView.STATE_LATE_JOIN) {
            if (_bleDelegate.isFlutterLiveIdle()) {
                // Mode 2 : aucun chrono demarre par Flutter -> sortie directe vers le menu
                _bleDelegate.exitFlutterFtmsReceiverToMenu();
                return true;
            }
            _bleDelegate.pauseSession();
            return true;
        } else if (state == RowerView.STATE_PAUSED) {
            var pIdx = _view.getPauseMenuIndex();
            if (_bleDelegate.isWristMode()) {
                if (pIdx == 0) {
                    _bleDelegate.resumeSession();
                } else if (pIdx == 1) {
                    openDataScreenConfig();
                } else if (pIdx == 2) {
                    _bleDelegate.saveAndExitSession();
                } else if (pIdx == 3) {
                    _bleDelegate.discardSession();
                }
            } else {
                if (pIdx == 0) {
                    _bleDelegate.resumeSession();
                } else if (pIdx == 1) {
                    openDataScreenConfig();
                } else if (pIdx == 2) {
                    _bleDelegate.reconnectBle();
                } else if (pIdx == 3) {
                    _bleDelegate.saveAndExitSession();
                } else if (pIdx == 4) {
                    _bleDelegate.discardSession();
                }
            }
            return true;
        } else if (state == RowerView.STATE_SAVE_MENU) {
            if (_view.getSaveMenuIndex() == 0) {
                _bleDelegate.savePendingSession();
            } else {
                _bleDelegate.discardPendingSession();
            }
            return true;
        } else if (state == RowerView.STATE_FINISHED) {
            _bleDelegate.exitFinishedToMenu();
            return true;
        } else if (state == RowerView.STATE_HISTORY) {
            _view.setAppState(RowerView.STATE_SUBMENU_MORE);
            return true;
        }

        return false;
    }

    // Handles DOWN / NEXT_PAGE button (and vertical swipe on touch watches)
    public function onNextPage() as Boolean {
        var state = _view.getAppState();

        if (state == RowerView.STATE_SCANNING) {
            // Allow entering Menu (Solo / History) even while BLE continues scanning
            _view.setAppState(RowerView.STATE_MENU);
            return true;
        } else if (state == RowerView.STATE_MENU) {
            _view.nextMainMenu();
            return true;
        } else if (state == RowerView.STATE_SUBMENU_MORE) {
            _view.nextSubMenu();
            return true;
        } else if (state == RowerView.STATE_PAIRING_INPUT) {
            return _pairingPickerDelegate.onNextPage();
        } else if (state == RowerView.STATE_PSEUDO_INPUT) {
            return _pseudoPickerDelegate.onNextPage();
        } else if (state == RowerView.STATE_PAIRING_STATUS) {
            _view.togglePairingStatusMenu();
            return true;
        } else if (state == RowerView.STATE_PIN_INPUT) {
            return _roomPinPickerDelegate.onNextPage();
        } else if (state == RowerView.STATE_LATE_CHOICE ||
                   state == RowerView.STATE_ROWER_MODE_CHOICE ||
                   state == RowerView.STATE_REMEMBER_CHOICE ||
                   state == RowerView.STATE_PRIVATE_ROOM_PROMPT ||
                   state == RowerView.STATE_PRIVATE_PAIRING_REQUIRED) {
            _view.toggleChoiceMenu();
            return true;
        } else if (state == RowerView.STATE_RACING || state == RowerView.STATE_LATE_JOIN) {
            _view.nextRacePage();
            return true;
        } else if (state == RowerView.STATE_PAUSED) {
            _view.nextPauseMenu();
            return true;
        } else if (state == RowerView.STATE_SAVE_MENU) {
            _view.nextSaveMenu();
            return true;
        } else if (state == RowerView.STATE_FINISHED) {
            _view.nextFinishPage();
            return true;
        }

        return false;
    }

    // Handles UP / PREVIOUS_PAGE button (and vertical swipe on touch watches)
    public function onPreviousPage() as Boolean {
        var state = _view.getAppState();

        if (state == RowerView.STATE_MENU) {
            _view.prevMainMenu();
            return true;
        } else if (state == RowerView.STATE_SUBMENU_MORE) {
            _view.prevSubMenu();
            return true;
        } else if (state == RowerView.STATE_PAIRING_INPUT) {
            return _pairingPickerDelegate.onPreviousPage();
        } else if (state == RowerView.STATE_PSEUDO_INPUT) {
            return _pseudoPickerDelegate.onPreviousPage();
        } else if (state == RowerView.STATE_PAIRING_STATUS) {
            _view.prevPairingStatusMenu();
            return true;
        } else if (state == RowerView.STATE_PIN_INPUT) {
            return _roomPinPickerDelegate.onPreviousPage();
        } else if (state == RowerView.STATE_LATE_CHOICE ||
                   state == RowerView.STATE_ROWER_MODE_CHOICE ||
                   state == RowerView.STATE_REMEMBER_CHOICE ||
                   state == RowerView.STATE_PRIVATE_ROOM_PROMPT ||
                   state == RowerView.STATE_PRIVATE_PAIRING_REQUIRED) {
            _view.toggleChoiceMenu();
            return true;
        } else if (state == RowerView.STATE_RACING || state == RowerView.STATE_LATE_JOIN) {
            _view.prevRacePage();
            return true;
        } else if (state == RowerView.STATE_PAUSED) {
            _view.prevPauseMenu();
            return true;
        } else if (state == RowerView.STATE_SAVE_MENU) {
            _view.prevSaveMenu();
            return true;
        } else if (state == RowerView.STATE_FINISHED) {
            _view.nextFinishPage();
            return true;
        }

        return false;
    }

    // Handles touchscreen tap (on Venu / Epix / Forerunner / Fenix touch) without pausing race on water drops
    public function onTap(clickEvent as ClickEvent) as Boolean {
        var state = _view.getAppState();
        if (state == RowerView.STATE_WELCOME) {
            proceedFromWelcome();
            return true;
        } else if (state == RowerView.STATE_ROWER_MODE_CHOICE) {
            confirmRowerModeChoice();
            return true;
        } else if (state == RowerView.STATE_REMEMBER_CHOICE) {
            confirmRememberChoice();
            return true;
        } else if (state == RowerView.STATE_SCANNING && _bleDelegate.getModel().isConnected()) {
            _view.setAppState(RowerView.STATE_MENU);
            return true;
        } else if (state == RowerView.STATE_PAIRING_INPUT) {
            return _pairingPickerDelegate.onTap(clickEvent);
        } else if (state == RowerView.STATE_PSEUDO_INPUT) {
            return _pseudoPickerDelegate.onTap(clickEvent);
        } else if (state == RowerView.STATE_PIN_INPUT) {
            return _roomPinPickerDelegate.onTap(clickEvent);
        } else if (state == RowerView.STATE_PRIVATE_ROOM_PROMPT) {
            var coords = clickEvent.getCoordinates();
            var h = System.getDeviceSettings().screenHeight;
            if (coords[1] >= (h * 66) / 100) {
                _bleDelegate.dismissDetectedPrivateRoom();
                _view.resetRoomPinDigits();
                _view.setAppState(RowerView.STATE_PIN_INPUT);
            } else {
                _bleDelegate.joinDetectedPrivateRoom();
            }
            return true;
        }
        return false;
    }

    // Handles touchscreen swipe gestures (Swipe UP = previous char, Swipe DOWN = next char)
    public function onSwipe(swipeEvent as SwipeEvent) as Boolean {
        var state = _view.getAppState();
        if (state == RowerView.STATE_PAIRING_INPUT) {
            return _pairingPickerDelegate.onSwipe(swipeEvent);
        } else if (state == RowerView.STATE_PSEUDO_INPUT) {
            return _pseudoPickerDelegate.onSwipe(swipeEvent);
        } else if (state == RowerView.STATE_PIN_INPUT) {
            return _roomPinPickerDelegate.onSwipe(swipeEvent);
        }
        return false;
    }

    // Handles BACK / ESC button
    public function onBack() as Boolean {
        var state = _view.getAppState();

        if (state == RowerView.STATE_WELCOME) {
            _bleDelegate.stopWristEstimator();
            _bleDelegate.disconnect();
            return false; // Quitte l'application Garmin proprement
        } else if (state == RowerView.STATE_ROWER_MODE_CHOICE) {
            _view.setAppState(RowerView.STATE_WELCOME);
            return true;
        } else if (state == RowerView.STATE_REMEMBER_CHOICE) {
            _view.setAppState(RowerView.STATE_ROWER_MODE_CHOICE);
            return true;
        } else if (state == RowerView.STATE_FLUTTER_FTMS_WAIT) {
            _bleDelegate.exitFlutterFtmsReceiverToMenu();
            return true;
        } else if (state == RowerView.STATE_SCANNING) {
            _bleDelegate.disconnect();
            return false; // Standard Garmin watch-app exit
        } else if (state == RowerView.STATE_MENU) {
            _bleDelegate.stopWristEstimator();
            _bleDelegate.disconnect();
            return false; // Quitte l'application Garmin proprement
        } else if (state == RowerView.STATE_SUBMENU_MORE) {
            _view.setAppState(RowerView.STATE_MENU);
            return true;
        } else if (state == RowerView.STATE_PAIRING_INPUT) {
            return _pairingPickerDelegate.onBack();
        } else if (state == RowerView.STATE_PSEUDO_INPUT) {
            return _pseudoPickerDelegate.onBack();
        } else if (state == RowerView.STATE_PAIRING_STATUS) {
            _view.setAppState(RowerView.STATE_MENU);
            return true;
        } else if (state == RowerView.STATE_PAIRING_RESULT) {
            if (UserManager.isPaired()) {
                _view.setAppState(RowerView.STATE_MENU);
                if (!_bleDelegate.isWristMode() && !_bleDelegate.getModel().isConnected()) {
                    _bleDelegate.startScan();
                }
            } else {
                _view.setAppState(RowerView.STATE_MENU);
            }
            return true;
        } else if (state == RowerView.STATE_PIN_INPUT) {
            return _roomPinPickerDelegate.onBack();
        } else if (state == RowerView.STATE_PRIVATE_ROOM_PROMPT) {
            _bleDelegate.dismissDetectedPrivateRoom();
            _view.setAppState(RowerView.STATE_MENU);
            return true;
        } else if (state == RowerView.STATE_PRIVATE_ROOM_WAIT) {
            _bleDelegate.cancelPrivateRoomWait();
            return true;
        } else if (state == RowerView.STATE_PRIVATE_PAIRING_REQUIRED) {
            _view.setAppState(RowerView.STATE_MENU);
            return true;
        } else if (state == RowerView.STATE_LATE_CHOICE || state == RowerView.STATE_LOBBY ||
                   state == RowerView.STATE_WAITING_START || state == RowerView.STATE_PENDING_APPROVAL) {
            _bleDelegate.leaveCurrentRaceOrSalon();
            return true;
        } else if (state == RowerView.STATE_HISTORY) {
            _view.setAppState(RowerView.STATE_SUBMENU_MORE);
            return true;
        } else if (state == RowerView.STATE_SAVE_MENU) {
            // Rester sur le menu de fin de course jusqu'au choix explicite Sauvegarder / Annuler
            return true;
        } else if (state == RowerView.STATE_FINISHED) {
            _bleDelegate.exitFinishedToMenu();
            return true;
        } else if (state == RowerView.STATE_COUNTDOWN_5S) {
            _bleDelegate.leaveCurrentRaceOrSalon();
            return true;
        } else if (state == RowerView.STATE_RACING || state == RowerView.STATE_LATE_JOIN) {
            if (_bleDelegate.isFlutterLiveIdle()) {
                // Mode 2 : aucun chrono demarre par Flutter -> sortie directe vers le menu
                _bleDelegate.exitFlutterFtmsReceiverToMenu();
                return true;
            }
            _bleDelegate.pauseSession();
            return true;
        } else if (state == RowerView.STATE_PAUSED) {
            _bleDelegate.resumeSession();
            return true;
        }

        return false;
    }

    private function openDataScreenConfig() as Void {
        var cfgView = new DataScreenConfigView();
        var cfgDelegate = new DataScreenConfigDelegate(cfgView);
        WatchUi.pushView(cfgView, cfgDelegate, WatchUi.SLIDE_LEFT);
    }
}
