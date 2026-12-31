import Toybox.WatchUi;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Math;
import Toybox.System;
import Toybox.Application.Storage;

class RowerView extends WatchUi.View {

    // Official Garmin App States (G1 to G9 + Modals)
    public static const STATE_SCANNING      = 0; // G1 : Connexion Rameur BLE (FTMS / SmartRow)
    public static const STATE_MENU          = 1; // G2 : Menu Principal
    public static const STATE_PIN_INPUT     = 2; // G3 : Saisie PIN 4 chiffres
    public static const STATE_LOBBY         = 3; // G4 : Salle d'attente
    public static const STATE_COUNTDOWN_5S  = 4; // G5 : Decompte synchrone 5s
    public static const STATE_RACING        = 5; // G6 : Grille Course Garmin (2 pages)
    public static const STATE_LATE_JOIN     = 6; // G7 : Grille Course Late-Join
    public static const STATE_FINISHED      = 7; // G8 : Arrivee & Podium (2 pages)
    public static const STATE_HISTORY       = 8; // G9 : Historique local
    public static const STATE_PAUSED        = 9; // Menu Pause
    public static const STATE_WAITING_START = 10; // Attente synchrone du depart
    public static const STATE_LATE_CHOICE   = 11; // Choix course en cours
    public static const STATE_BOTS_PROMPT   = 12; // Choix ajout de bots
    public static const STATE_PENDING_APPROVAL = 13; // En attente de validation par l'hote (salon prive)
    public static const STATE_PAIRING_INPUT    = 14; // Saisie code 6 caracteres appairage web
    public static const STATE_PAIRING_STATUS   = 15; // Mon Profil & Identifiant (statut, edition pseudo invite, reinitialisation)
    public static const STATE_PAIRING_RESULT   = 16; // Confirmation succes / erreur
    public static const STATE_PSEUDO_INPUT     = 17; // Saisie pseudo invite local (UnifiedCodePickerView)
    public static const STATE_SUBMENU_MORE     = 18; // G10 : Sous-menu Autres choix
    public static const STATE_WELCOME          = 19; // G0 : Message d'accueil / invitation rowerrace.com
    public static const STATE_ROWER_MODE_CHOICE = 20; // Choix source : Rameur BLE vs Montre
    public static const STATE_REMEMBER_CHOICE   = 21; // Choix de memoriser la preference rameur/montre
    public static const STATE_PRIVATE_ROOM_PROMPT = 22; // Salon prive detecte automatiquement (1 clic)
    public static const STATE_PRIVATE_ROOM_WAIT   = 23; // Attente active de reception automatique du PIN
    public static const STATE_PRIVATE_PAIRING_REQUIRED = 24; // Invite appairage ou PIN si montre non appairee
    public static const STATE_SAVE_MENU                = 25; // Menu fin de course : Sauvegarder ou Annuler
    public static const STATE_FLUTTER_FTMS_WAIT        = 26; // Mode 2 : Recepteur FTMS Flutter connecte, pret pour .fit auto

    // Garmin Pro Dark Carbon Palette (64-color MIP & AMOLED compatible)
    private static const COL_BG        = Graphics.COLOR_BLACK;
    private static const COL_PRIMARY   = Graphics.COLOR_WHITE;
    private static const COL_MUTED     = Graphics.COLOR_LT_GRAY;
    private static const COL_GRID      = Graphics.COLOR_DK_GRAY;
    private static const COL_ACCENT    = Graphics.COLOR_YELLOW;
    private static const COL_CYAN      = Graphics.COLOR_BLUE;
    private static const COL_GOOD      = Graphics.COLOR_GREEN;
    private static const COL_WARN      = Graphics.COLOR_ORANGE;
    private static const COL_ALERT     = Graphics.COLOR_RED;
    private static const COL_PILL_BG   = Graphics.COLOR_DK_BLUE;

    private var _model as RowerDataModel;
    private var _currentState as Number = STATE_WELCOME;

    // Navigation & Page indices
    private var _mainMenuIndex as Number = 0;   // 0..3
    private var _subMenuIndex as Number = 0;    // 0..2
    private var _pauseMenuIndex as Number = 0;  // 0..2
    private var _saveMenuIndex as Number = 0;   // 0 = Sauvegarder, 1 = Annuler
    private var _choiceMenuIndex as Number = 0; // 0..1 (Late choice & Bots prompt)
    private var _racePage as Number = 0;        // 0 = Main 2x2 Race Grid, 1 = Gaps & Averages 2x2 Grid
    private var _finishPage as Number = 0;      // 0 = Finish Stats 2x2 Grid, 1 = Official Top 3 Podium

    // Composant unifié de saisie (Appairage 6 caractères, Salon Privé 5 caractères, Pseudo Invité 6 caractères)
    private var _pairingPicker as UnifiedCodePickerView;
    private var _roomPinPicker as UnifiedCodePickerView;
    private var _pseudoPicker as UnifiedCodePickerView;
    private var _assignedLane as Number = 1;

    // Garmin Pairing Result & Status State
    private var _pairingSuccess as Boolean = false;
    private var _pairingResultMessage as String = "";
    private var _detectedRoomId as String = "";
    private var _detectedRoomPin as String = "";
    private var _detectedRoomName as String = "";
    private var _detectedRoomDistance as Number = 0;
    private var _pairingDismissTimer as Number = 0;
    private var _pairingStatusMenuIndex as Number = 0;
    private var _pairingCompletedCallback as Method? = null;
    private var _roomPinCompletedCallback as Method? = null;
    private var _pseudoCompletedCallback as Method? = null;

    // G5 5-second countdown
    private var _countdown5sValue as Number = 5;

    // Race & Lobby state
    private var _userId as String = "";
    private var _raceMode as String = "race";
    private var _nextRaceCountdown as Number = 600;
    private var _connectedPlayers as Number = 1;
    private var _targetDistance as Number = 10000;
    private var _currentRank as Number = 1;
    private var _totalRacers as Number = 1;
    private var _distToLeader as Number = 0;
    private var _distToPrev as Number = 0;
    private var _distToNext as Number = 0;
    private var _finalRank as Number = 1;
    private var _top3Podium as Array<Dictionary> = [] as Array<Dictionary>;
    private var _netDistance as Number = 0;
    private var _progressPercent as Float = 0.0f;
    private var _isLateJoiner as Boolean = false;
    private var _hasBotsEnabled as Boolean = false;
    private var _isAbandoned as Boolean = false;
    private var _gameRemainingSeconds as Number = 3300; // Max 55 minutes remaining timer

    // Warning toast overlay
    private var _warningText as String? = null;
    private var _warningUntilTimerMs as Number = 0;
    private var _falseStartLocked as Boolean = false;
    private var _postRacePauseSec as Number = 0;
    private var _warningIsSuccess as Boolean = false;

    // User Career Stats (shown in Lobby G4 grid)
    private var _userPoints as Number = 0;
    private var _userGeneralRank as Number = 1;
    private var _userTotalPlayers as Number = 1;
    private var _userLastRank as Number = 0;
    private var _userBestRank as Number = 0;
    private var _waitingStatusMessage as String = "";
    private var _isPrivateSalon as Boolean = false;
    private var _privateGameMode as String = "";
    private var _startMode as String = "manual";
    private var _pendingRowerMode as String = "ble";
    private var _flutterLifecycleState as Number = 0; // 0=waiting, 1=countdown, 2=racing, 3=paused, 4=finished, 5=abandoned

    public function initialize(model as RowerDataModel) {
        View.initialize();
        _model = model;
        _userId = UserManager.getUserId();
        I18n.init();
        _pairingPicker = new UnifiedCodePickerView(5, I18n.getText("PICKER_ENTER_CODE"), method(:onPairingCodeCompleted));
        _roomPinPicker = new UnifiedCodePickerView(5, I18n.getText("PICKER_ENTER_CODE"), method(:onRoomPinCompleted));
        _pseudoPicker = new UnifiedCodePickerView(6, I18n.getText("PICKER_MY_PSEUDO"), method(:onPseudoCompleted));
        _pseudoPicker.setAllowSpace(true);
        // Lancement direct sur l'ecran d'accueil rowerrace.com (G0)
        _currentState = STATE_WELCOME;
    }

    public function setPairingCompletedCallback(cb as Method?) as Void {
        _pairingCompletedCallback = cb;
    }

    public function setRoomPinCompletedCallback(cb as Method?) as Void {
        _roomPinCompletedCallback = cb;
    }

    public function setPseudoCompletedCallback(cb as Method?) as Void {
        _pseudoCompletedCallback = cb;
    }

    public function onPairingCodeCompleted(code as String) as Void {
        if (_pairingCompletedCallback != null) {
            (_pairingCompletedCallback as Method).invoke(code);
        }
    }

    public function onRoomPinCompleted(pin as String) as Void {
        if (_roomPinCompletedCallback != null) {
            (_roomPinCompletedCallback as Method).invoke(pin);
        }
    }

    public function onPseudoCompleted(pseudo as String) as Void {
        if (_pseudoCompletedCallback != null) {
            (_pseudoCompletedCallback as Method).invoke(pseudo);
        }
    }

    public function getPairingPicker() as UnifiedCodePickerView {
        return _pairingPicker;
    }

    public function getRoomPinPicker() as UnifiedCodePickerView {
        return _roomPinPicker;
    }

    public function getPseudoPicker() as UnifiedCodePickerView {
        return _pseudoPicker;
    }

    public function resetPseudoDigits() as Void {
        _pseudoPicker.reset();
    }

    public function setAppState(state as Number) as Void {
        _currentState = state;
        if (state == STATE_MENU) {
            resetLobbyState();
            resetRaceSessionDisplay();
            _mainMenuIndex = 0;
        } else if (state == STATE_SUBMENU_MORE) {
            _subMenuIndex = 0;
        } else if (state == STATE_PAUSED) {
            _pauseMenuIndex = 0;
        } else if (state == STATE_LATE_CHOICE || state == STATE_BOTS_PROMPT ||
                   state == STATE_ROWER_MODE_CHOICE || state == STATE_REMEMBER_CHOICE ||
                   state == STATE_PRIVATE_ROOM_PROMPT || state == STATE_PRIVATE_PAIRING_REQUIRED) {
            _choiceMenuIndex = 0;
        }
        WatchUi.requestUpdate();
    }

    public function resetLobbyState() as Void {
        _nextRaceCountdown = 600;
        _isPrivateSalon = false;
        _privateGameMode = "";
        _startMode = "manual";
        _connectedPlayers = 1;
        _assignedLane = 1;
        _hasBotsEnabled = false;
        _falseStartLocked = false;
        WatchUi.requestUpdate();
    }

    public function resetRaceSessionDisplay() as Void {
        _netDistance = 0;
        _progressPercent = 0.0f;
        _currentRank = 1;
        _totalRacers = 1;
        _distToLeader = 0;
        _distToPrev = 0;
        _distToNext = 0;
        _waitingStatusMessage = "";
        _isAbandoned = false;
        _falseStartLocked = false;
        _racePage = 0;
        _finishPage = 0;
    }

    public function setDetectedPrivateRoom(roomId as String, pin as String, roomName as String, distance as Number) as Void {
        _detectedRoomId = roomId;
        _detectedRoomPin = pin;
        _detectedRoomName = roomName;
        _detectedRoomDistance = distance;
    }

    public function getDetectedRoomId() as String {
        return _detectedRoomId;
    }

    public function getDetectedRoomPin() as String {
        return _detectedRoomPin;
    }

    public function getAppState() as Number {
        return _currentState;
    }

    public function setRaceMode(mode as String) as Void {
        _raceMode = mode;
    }

    public function resetRacePages() as Void {
        _racePage = 0;
        _finishPage = 0;
    }

    public function nextRacePage() as Void {
        _racePage = (_racePage + 1) % 2;
        WatchUi.requestUpdate();
    }

    public function prevRacePage() as Void {
        _racePage = (_racePage + 1) % 2;
        WatchUi.requestUpdate();
    }

    public function nextFinishPage() as Void {
        _finishPage = (_finishPage + 1) % 2;
        WatchUi.requestUpdate();
    }

    public function updateRowerData(model as RowerDataModel, netDist as Number, progress as Float) as Void {
        _model = model;
        _netDistance = netDist;
        _progressPercent = progress;
    }

    public function setLiveRank(rk as Number, tot as Number, dLeader as Number, dPrev as Number, dNext as Number) as Void {
        _currentRank = rk;
        _totalRacers = tot;
        _distToLeader = dLeader;
        _distToPrev = dPrev;
        _distToNext = dNext;
        WatchUi.requestUpdate();
    }

    public function getCurrentRank() as Number {
        return _currentRank;
    }

    public function getPage1BottomRightLabel() as String {
        if (_raceMode.equals("solo")) {
            return I18n.getText("GRID_REM");
        }
        return I18n.getText("GRID_RANK");
    }

    public function getPage1BottomRightValue() as String {
        if (_raceMode.equals("solo")) {
            var rem = _targetDistance - _netDistance;
            if (rem < 0) { rem = 0; }
            return rem.format("%d");
        }
        if (_currentRank > 0) {
            if (_totalRacers > 1) {
                return _currentRank.format("%d") + "/" + _totalRacers.format("%d");
            }
            return _currentRank.format("%d");
        }
        return "--";
    }

    public function getNetDistance() as Number {
        return _netDistance;
    }

    public function getTotalRacers() as Number {
        return _totalRacers;
    }

    public function getDistToPrev() as Number {
        return _distToPrev;
    }

    public function getDistToNext() as Number {
        return _distToNext;
    }

    public function getDistToLeader() as Number {
        return _distToLeader;
    }

    public function getTargetDistance() as Number {
        return _targetDistance;
    }

    public function getProgressPercent() as Float {
        return _progressPercent;
    }

    public function getRaceMode() as String {
        return _raceMode;
    }

    public function isSolo() as Boolean {
        return _raceMode.equals("solo");
    }

    public function getRankValueColor() as Number {
        if (!_raceMode.equals("solo") && _currentRank > 0) {
            if (_currentRank == 1) {
                return COL_GOOD;
            } else if (_currentRank <= 3) {
                return COL_ACCENT;
            }
        }
        return COL_PRIMARY;
    }

    public function setLobbyInfo(countdown as Number, players as Number, targetDist as Number) as Void {
        _nextRaceCountdown = countdown;
        _connectedPlayers = players;
        _targetDistance = targetDist;
        WatchUi.requestUpdate();
    }

    public function setGameRemainingSeconds(remSec as Number) as Void {
        _gameRemainingSeconds = remSec;
        WatchUi.requestUpdate();
    }

    public function getGameRemainingSeconds() as Number {
        return _gameRemainingSeconds;
    }

    public function getSaveMenuIndex() as Number {
        return _saveMenuIndex;
    }

    public function nextSaveMenu() as Void {
        _saveMenuIndex = (_saveMenuIndex + 1) % 2;
        WatchUi.requestUpdate();
    }

    public function prevSaveMenu() as Void {
        _saveMenuIndex = (_saveMenuIndex + 1) % 2;
        WatchUi.requestUpdate();
    }

    public function resetSaveMenu() as Void {
        _saveMenuIndex = 0;
    }

    public function setFinishResults(rank as Number, podium as Array<Dictionary>) as Void {
        setFinishResultsEx(rank, podium, false);
    }

    public function setFinishResultsEx(rank as Number, podium as Array<Dictionary>, isAbandoned as Boolean) as Void {
        _finalRank = rank;
        _top3Podium = podium;
        _finishPage = 0;
        _isAbandoned = isAbandoned;
        _postRacePauseSec = 120;
        _currentState = STATE_FINISHED;

        // Persist compact session entry in local Storage for G9 History
        try {
            var hist = Storage.getValue("local_race_history");
            var list = (hist != null && hist instanceof Array) ? (hist as Array<Dictionary>) : ([] as Array<Dictionary>);
            var distRecorded = (_netDistance > 0) ? _netDistance : _model.totalDistance;
            var item = {
                "distance" => distRecorded,
                "rank" => rank,
                "timeSec" => _model.elapsedTime,
                "avgW" => _model.avgPower
            };
            list.add(item);
            if (list.size() > 5) {
                list = list.slice(list.size() - 5, list.size()) as Array<Dictionary>;
            }
            Storage.setValue("local_race_history", list);
        } catch (ex) {
        }

        WatchUi.requestUpdate();
    }

    public function setUserStats(pts as Number, genR as Number, totalP as Number, lastR as Number, bestR as Number) as Void {
        _userPoints = pts;
        _userGeneralRank = genR;
        _userTotalPlayers = totalP;
        _userLastRank = lastR;
        _userBestRank = bestR;
        WatchUi.requestUpdate();
    }

    public function showWarning(text as String, durationSec as Number) as Void {
        _warningText = text;
        _warningIsSuccess = isSuccessNotification(text);
        _warningUntilTimerMs = System.getTimer() + (durationSec * 1000);
        WatchUi.requestUpdate();
    }

    public function showSuccess(text as String, durationSec as Number) as Void {
        _warningText = text;
        _warningIsSuccess = true;
        _warningUntilTimerMs = System.getTimer() + (durationSec * 1000);
        WatchUi.requestUpdate();
    }

    public function isWarningSuccess() as Boolean {
        return _warningIsSuccess;
    }

    public static function isSuccessNotification(text as String) as Boolean {
        var lower = text.toLower();
        return (lower.find("connecte") != null ||
                lower.find("connecté") != null ||
                lower.find("connected") != null ||
                lower.find("conectado") != null ||
                lower.find("connesso") != null ||
                lower.find("verbunden") != null ||
                lower.find("pret") != null ||
                lower.find("prêt") != null ||
                lower.find("ready") != null ||
                lower.find("listo") != null ||
                lower.find("pronto") != null ||
                lower.find("bereit") != null ||
                lower.find("reconnexion") != null ||
                lower.find("reconnecting") != null ||
                lower.find("reconectando") != null ||
                lower.find("riconnessione") != null ||
                lower.find("succes") != null ||
                lower.find("succès") != null ||
                lower.find("success") != null ||
                lower.find("erfolg") != null ||
                lower.find("approved") != null ||
                lower.find("valide") != null ||
                lower.find("validado") != null ||
                lower.find("approvato") != null ||
                lower.find("aprovado") != null ||
                lower.find("freigegeben") != null ||
                lower.find("bienvenue") != null ||
                lower.find("welcome") != null ||
                lower.find("willkommen") != null ||
                lower.find("bienvenido") != null ||
                lower.find("benvenuto") != null ||
                lower.find("bem-vindo") != null ||
                lower.find("verbonden") != null ||
                lower.find("klaar") != null ||
                lower.find("welkom") != null ||
                lower.find("gekoppeld") != null ||
                lower.find("goedgekeurd") != null ||
                lower.find("herverbinden") != null ||
                lower.find("ok") != null);
    }

    public function getBleProtocolColor() as Number {
        if (_model.connectionState == RowerDataModel.STATE_CONNECTED_FLUTTER_FTMS) {
            return _model.isFlutterReceiverReconnecting ? COL_WARN : COL_CYAN;
        } else if (_model.isConnected()) {
            return COL_GOOD;
        } else if (_model.connectionState == RowerDataModel.STATE_CONNECTING) {
            return COL_ACCENT;
        }
        return COL_MUTED;
    }

    public function setFlutterLifecycleState(code as Number) as Void {
        _flutterLifecycleState = code;
        WatchUi.requestUpdate();
    }

    public function getFlutterLifecycleState() as Number {
        return _flutterLifecycleState;
    }

    public function setFalseStartLocked(locked as Boolean) as Void {
        _falseStartLocked = locked;
    }

    public function isFalseStartLocked() as Boolean {
        return _falseStartLocked;
    }

    public function setPostRacePauseSec(sec as Number) as Void {
        _postRacePauseSec = sec;
        WatchUi.requestUpdate();
    }

    public function getPostRacePauseSec() as Number {
        return _postRacePauseSec;
    }

    public function setIsLateJoiner(isLate as Boolean) as Void {
        _isLateJoiner = isLate;
    }

    public function set5sCountdown(val as Number) as Void {
        _countdown5sValue = val;
    }

    public function getMainMenuItemCount() as Number {
        return 4; // 0: Course publique, 1: Entrer un code PIN, 2: Ramer off-line, 3: Autres choix
    }

    // Menu navigation helpers
    public function nextMainMenu() as Void {
        var count = getMainMenuItemCount();
        _mainMenuIndex = (_mainMenuIndex + 1) % count;
        WatchUi.requestUpdate();
    }

    public function prevMainMenu() as Void {
        var count = getMainMenuItemCount();
        _mainMenuIndex = (_mainMenuIndex + count - 1) % count;
        WatchUi.requestUpdate();
    }

    public function getMainMenuIndex() as Number {
        return _mainMenuIndex;
    }

    public function nextSubMenu() as Void {
        var count = getSubMenuItemCount();
        _subMenuIndex = (_subMenuIndex + 1) % count;
        WatchUi.requestUpdate();
    }

    public function prevSubMenu() as Void {
        var count = getSubMenuItemCount();
        _subMenuIndex = (_subMenuIndex + count - 1) % count;
        WatchUi.requestUpdate();
    }

    public function getSubMenuIndex() as Number {
        return _subMenuIndex;
    }

    public function getSubMenuItemCount() as Number {
        return 5;
    }

    public function nextPauseMenu() as Void {
        var count = _model.isWristMode() ? 4 : 5;
        _pauseMenuIndex = (_pauseMenuIndex + 1) % count;
        WatchUi.requestUpdate();
    }

    public function prevPauseMenu() as Void {
        var count = _model.isWristMode() ? 4 : 5;
        _pauseMenuIndex = (_pauseMenuIndex + count - 1) % count;
        WatchUi.requestUpdate();
    }

    public function setPendingRowerMode(mode as String) as Void {
        _pendingRowerMode = mode;
    }

    public function getPendingRowerMode() as String {
        return _pendingRowerMode;
    }

    public function getPauseMenuIndex() as Number {
        return _pauseMenuIndex;
    }

    public function toggleChoiceMenu() as Void {
        _choiceMenuIndex = (_choiceMenuIndex + 1) % 2;
        WatchUi.requestUpdate();
    }

    public function getChoiceMenuIndex() as Number {
        return _choiceMenuIndex;
    }

    public function getUserLogin() as String {
        return UserManager.getDisplayPseudo();
    }

    public function setAssignedLane(lane as Number) as Void {
        _assignedLane = lane;
        WatchUi.requestUpdate();
    }

    public function setWaitingStatusMessage(msg as String) as Void {
        _waitingStatusMessage = msg;
        WatchUi.requestUpdate();
    }

    public function getWaitingStatusMessage() as String {
        return _waitingStatusMessage;
    }

    public function getAssignedLane() as Number {
        return _assignedLane;
    }

    // PIN helpers (5 alphanumeric characters 0..9 and A..Z via UnifiedCodePickerView)
    public function cyclePinDigit(delta as Number) as Void {
        _roomPinPicker.cycleChar(delta);
    }

    public function incrementPinDigit() as Void {
        _roomPinPicker.cycleChar(1);
    }

    public function decrementPinDigit() as Void {
        _roomPinPicker.cycleChar(-1);
    }

    public function advancePinDigit() as Boolean {
        return _roomPinPicker.confirmCurrentChar();
    }

    public function backspacePinDigit() as Boolean {
        return _roomPinPicker.backspaceOrCancel();
    }

    public function resetPinDigits() as Void {
        _roomPinPicker.reset();
    }

    public function resetRoomPinDigits() as Void {
        _roomPinPicker.reset();
    }

    public function getFormattedPin() as String {
        return _roomPinPicker.getFormattedCode();
    }

    // Garmin Pairing 6-char Code Helpers (via UnifiedCodePickerView)
    public function advancePairingSlot() as Boolean {
        return _pairingPicker.confirmCurrentChar();
    }

    public function backspacePairingSlot() as Boolean {
        return _pairingPicker.backspaceOrCancel();
    }

    public function cyclePairingChar(delta as Number) as Void {
        _pairingPicker.cycleChar(delta);
    }

    public function resetPairingDigits() as Void {
        _pairingPicker.reset();
    }

    public function getPairingLength() as Number {
        return _pairingPicker.getCodeLength();
    }

    public function getCurrentPairingSlotChar() as String {
        return _pairingPicker.getCurrentChar();
    }

    public function getFormattedPairingCode() as String {
        return _pairingPicker.getFormattedCode();
    }

    public function togglePairingStatusMenu() as Void {
        _pairingStatusMenuIndex = (_pairingStatusMenuIndex + 1) % 3;
        WatchUi.requestUpdate();
    }

    public function prevPairingStatusMenu() as Void {
        _pairingStatusMenuIndex = (_pairingStatusMenuIndex + 2) % 3;
        WatchUi.requestUpdate();
    }

    public function resetPairingStatusMenu() as Void {
        _pairingStatusMenuIndex = 0;
    }

    public function getPairingStatusMenuIndex() as Number {
        return _pairingStatusMenuIndex;
    }

    public function onPairingDone(success as Boolean, message as String) as Void {
        _pairingSuccess = success;
        _pairingResultMessage = message;
        _currentState = STATE_PAIRING_RESULT;
        if (success) {
            _pairingDismissTimer = System.getTimer() + 2500;
        } else {
            _pairingDismissTimer = 0;
        }
        WatchUi.requestUpdate();
    }

    public function onPairingResetComplete() as Void {
        _pairingSuccess = true;
        _pairingResultMessage = I18n.getText("PAIR_RESET_DONE");
        _currentState = STATE_PAIRING_RESULT;
        WatchUi.requestUpdate();
    }

    // Countdown & Lobby getters
    public function decrementCountdown() as Void {
        if (_nextRaceCountdown > 0) {
            _nextRaceCountdown--;
        }
    }

    public function getCountdown() as Number {
        return _nextRaceCountdown;
    }

    public function getConnectedPlayers() as Number {
        return _connectedPlayers;
    }

    public function isBotsEnabled() as Boolean {
        return _hasBotsEnabled;
    }

    public function setBotsEnabled(enabled as Boolean) as Void {
        _hasBotsEnabled = enabled;
        WatchUi.requestUpdate();
    }

    public function setPrivateSalonMode(isPrivate as Boolean, mode as String) as Void {
        _isPrivateSalon = isPrivate;
        _privateGameMode = mode;
        WatchUi.requestUpdate();
    }

    public function setStartMode(sm as String) as Void {
        _startMode = sm;
        WatchUi.requestUpdate();
    }

    public function getStartMode() as String {
        return _startMode;
    }

    public function isPrivateSalon() as Boolean {
        return _isPrivateSalon;
    }

    public function getPrivateGameMode() as String {
        return _privateGameMode;
    }

    // =========================================================================
    // MAIN RENDER DISPATCHER
    // =========================================================================
    public function onUpdate(dc as Graphics.Dc) as Void {
        var w = dc.getWidth();
        var h = dc.getHeight();

        dc.setColor(COL_BG, COL_BG);
        dc.clear();

        if (_currentState == STATE_WELCOME) {
            drawWelcomeScreen(dc, w, h);
        } else if (_currentState == STATE_SCANNING) {
            drawG1ConnectionScreen(dc, w, h);
        } else if (_currentState == STATE_FLUTTER_FTMS_WAIT) {
            drawMode2FlutterFtmsWaitScreen(dc, w, h);
        } else if (_currentState == STATE_MENU) {
            var menuItems = [] as Array<String>;
            menuItems.add(I18n.getText("MENU_PUBLIC"));
            menuItems.add(I18n.getText("MENU_PRIVATE"));
            menuItems.add(I18n.getText("MENU_SOLO"));
            menuItems.add(I18n.getText("MENU_MORE"));
            if (_mainMenuIndex >= menuItems.size()) {
                _mainMenuIndex = 0;
            }
            var menuSub = getBleProtocolTag();
            _userId = UserManager.getDisplayPseudo();
            if (_userId.length() > 0) {
                menuSub = menuSub + " | " + I18n.getText("KAYAK_LABEL") + _userId;
            }
            drawGarminMenuScreen(
                dc,
                I18n.getText("MENU_TITLE"),
                COL_ACCENT,
                menuSub,
                menuItems,
                _mainMenuIndex,
                I18n.getText("MENU_FOOTER")
            );
        } else if (_currentState == STATE_SUBMENU_MORE) {
            var subItems = [] as Array<String>;
            subItems.add(I18n.getText("KAYAK_LABEL") + UserManager.getDisplayPseudo());
            subItems.add(I18n.getText("MENU_DATA_SCREENS"));
            subItems.add(I18n.getText("MENU_HISTORY"));
            subItems.add(I18n.getText("MENU_RESET_ROWER_MODE"));
            subItems.add(I18n.getText("MENU_LANGUAGE") + I18n.getLanguageModeLabel());
            if (_subMenuIndex >= subItems.size()) {
                _subMenuIndex = 0;
            }
            var subTitle = I18n.getText("SUBMENU_MORE_TITLE");
            drawGarminMenuScreen(
                dc,
                subTitle,
                COL_ACCENT,
                "",
                subItems,
                _subMenuIndex,
                I18n.getText("MENU_FOOTER")
            );
        } else if (_currentState == STATE_ROWER_MODE_CHOICE) {
            var modeItems = [
                I18n.getText("MODE_CHOICE_BLE"),
                I18n.getText("MODE_CHOICE_WRIST")
            ] as Array<String>;
            drawGarminMenuScreen(
                dc,
                I18n.getText("MODE_CHOICE_TITLE"),
                COL_ACCENT,
                "",
                modeItems,
                _choiceMenuIndex,
                I18n.getText("NAV_CHOICE_OK")
            );
        } else if (_currentState == STATE_REMEMBER_CHOICE) {
            var remItems = [
                I18n.getText("REMEMBER_YES"),
                I18n.getText("REMEMBER_NO")
            ] as Array<String>;
            var remSub = _pendingRowerMode.equals("wrist")
                ? I18n.getText("MODE_CHOICE_WRIST")
                : I18n.getText("MODE_CHOICE_BLE");
            drawGarminMenuScreen(
                dc,
                I18n.getText("REMEMBER_CHOICE_TITLE"),
                COL_ACCENT,
                remSub,
                remItems,
                _choiceMenuIndex,
                I18n.getText("NAV_CHOICE_OK")
            );
        } else if (_currentState == STATE_PRIVATE_ROOM_PROMPT) {
            drawPrivateRoomPromptScreen(dc, w, h);
        } else if (_currentState == STATE_PRIVATE_ROOM_WAIT) {
            drawPrivateRoomWaitScreen(dc, w, h);
        } else if (_currentState == STATE_PRIVATE_PAIRING_REQUIRED) {
            drawPrivatePairingRequiredScreen(dc, w, h);
        } else if (_currentState == STATE_PIN_INPUT) {
            drawG3PinInput(dc, w, h);
        } else if (_currentState == STATE_PENDING_APPROVAL) {
            drawPendingApprovalScreen(dc, w, h);
        } else if (_currentState == STATE_PAIRING_INPUT) {
            drawPairingInput(dc, w, h);
        } else if (_currentState == STATE_PSEUDO_INPUT) {
            _pseudoPicker.setScreenTitle(I18n.getText("PICKER_MY_PSEUDO"));
            _pseudoPicker.renderToDc(dc, w, h);
        } else if (_currentState == STATE_PAIRING_STATUS) {
            drawPairingStatus(dc, w, h);
        } else if (_currentState == STATE_PAIRING_RESULT) {
            if (_pairingSuccess && _pairingDismissTimer > 0 && System.getTimer() > _pairingDismissTimer) {
                _pairingDismissTimer = 0;
                _currentState = STATE_MENU;
            }
            drawPairingResult(dc, w, h);
        } else if (_currentState == STATE_LOBBY || _currentState == STATE_WAITING_START) {
            drawG4LobbyGrid(dc, w, h);
        } else if (_currentState == STATE_COUNTDOWN_5S) {
            drawG5Countdown(dc, w, h);
        } else if (_currentState == STATE_RACING || _currentState == STATE_LATE_JOIN) {
            drawG6RacingCockpit(dc, w, h);
        } else if (_currentState == STATE_FINISHED) {
            drawG8Finished(dc, w, h);
        } else if (_currentState == STATE_SAVE_MENU) {
            var saveItems = [
                I18n.getText("SAVE_MENU_SAVE"),
                I18n.getText("SAVE_MENU_CANCEL")
            ] as Array<String>;
            if (_saveMenuIndex >= saveItems.size()) {
                _saveMenuIndex = 0;
            }
            drawGarminMenuScreen(
                dc,
                I18n.getText("FINISHED_TITLE"),
                COL_GOOD,
                _model.formatTime(_model.elapsedTime) + "  |  " + _netDistance + "m",
                saveItems,
                _saveMenuIndex,
                I18n.getText("NAV_CHOICE_OK")
            );
        } else if (_currentState == STATE_HISTORY) {
            drawG9History(dc, w, h);
        } else if (_currentState == STATE_PAUSED) {
            var pauseItems = [] as Array<String>;
            pauseItems.add(I18n.getText("MENU_RESUME"));
            pauseItems.add(I18n.getText("MENU_DATA_SCREENS"));
            if (!_model.isWristMode()) {
                pauseItems.add(I18n.getText("MENU_RECONNECT_BLE"));
            }
            pauseItems.add(I18n.getText("MENU_SAVE_EXIT"));
            pauseItems.add(I18n.getText("MENU_ABANDON"));
            if (_pauseMenuIndex >= pauseItems.size()) {
                _pauseMenuIndex = 0;
            }
            drawGarminMenuScreen(
                dc,
                I18n.getText("PAUSED_TITLE"),
                COL_WARN,
                _model.formatTime(_model.elapsedTime) + "  |  " + _netDistance + "m",
                pauseItems,
                _pauseMenuIndex,
                I18n.getText("MENU_FOOTER")
            );
        } else if (_currentState == STATE_LATE_CHOICE) {
            var lateItems = [
                I18n.getText("LATE_OPT_JOIN"),
                I18n.getText("LATE_OPT_WAIT")
            ] as Array<String>;
            drawGarminMenuScreen(
                dc,
                I18n.getText("LATE_TITLE"),
                COL_WARN,
                "" + _connectedPlayers + " " + I18n.getText("CELL_RACERS"),
                lateItems,
                _choiceMenuIndex,
                I18n.getText("MENU_FOOTER")
            );
        }

        // Draw non-overlapping warning banner if active
        if (_warningText != null) {
            if (System.getTimer() < _warningUntilTimerMs) {
                drawWarningBanner(dc, w, h, _warningText as String);
            } else {
                _warningText = null;
            }
        }
    }

    // =========================================================================
    // GARMIN PROPORTIONAL GEOMETRY & ANTI-OVERLAP GRID ENGINE
    // =========================================================================

    //! Compute safe horizontal pixel width inside circular bezel across [yTop..yBot]
    private function getSafeWidthAtY(w as Number, h as Number, yTop as Number, yBot as Number) as Number {
        var minDim = (w < h) ? w : h;
        var r = (minDim / 2) - 8;
        var cy = h / 2;
        var dTop = (yTop > cy) ? (yTop - cy) : (cy - yTop);
        var dBot = (yBot > cy) ? (yBot - cy) : (cy - yBot);
        var dy = (dTop > dBot) ? dTop : dBot;
        if (dy >= (r - 12)) {
            return (w * 42) / 100;
        }
        var sq = (r * r) - (dy * dy);
        var halfChord = Math.sqrt(sq.toFloat()).toNumber();
        var safeW = (halfChord * 2) - 8;
        var capW = w - 16;
        return (safeW < capW) ? safeW : capW;
    }

    //! True only if string contains glyphs supported by Garmin FONT_NUMBER_* fonts
    private function isNumericFontSafe(text as String) as Boolean {
        if (text.length() == 0) {
            return false;
        }
        var chars = text.toCharArray();
        for (var i = 0; i < chars.size(); i++) {
            var c = chars[i];
            var ok = ((c >= '0' && c <= '9') || c == ':' || c == '.' || c == '-' || c == '+' || c == ' ');
            if (!ok) {
                return false;
            }
        }
        return true;
    }

    private function isNumberFont(f as Graphics.FontDefinition) as Boolean {
        return (f == Graphics.FONT_NUMBER_MILD ||
                f == Graphics.FONT_NUMBER_MEDIUM ||
                f == Graphics.FONT_NUMBER_HOT ||
                f == Graphics.FONT_NUMBER_THAI_HOT);
    }

    //! Select largest candidate font that fits strictly inside (maxW x maxH)
    private function fitFontToBox(
        dc as Graphics.Dc,
        text as String,
        candidates as Array<Graphics.FontDefinition>,
        maxW as Number,
        maxH as Number
    ) as Graphics.FontDefinition {
        var numSafe = isNumericFontSafe(text);
        for (var i = 0; i < candidates.size(); i++) {
            var f = candidates[i];
            if (isNumberFont(f) && !numSafe) {
                continue;
            }
            var tw = dc.getTextWidthInPixels(text, f);
            var th = dc.getFontHeight(f);
            if (tw <= maxW && th <= maxH) {
                return f;
            }
        }
        return Graphics.FONT_XTINY;
    }

    //! Truncate text cleanly so it never overflows maxW in given font
    private function truncateToWidth(dc as Graphics.Dc, text as String, font as Graphics.FontDefinition, maxW as Number) as String {
        if (dc.getTextWidthInPixels(text, font) <= maxW || text.length() <= 3) {
            return text;
        }
        var cur = text;
        while (cur.length() > 3 && dc.getTextWidthInPixels(cur + "..", font) > maxW) {
            var nextSub = cur.substring(0, cur.length() - 1);
            if (nextSub == null) {
                break;
            }
            cur = nextSub;
        }
        return cur + "..";
    }

    //! Render a single Garmin Grid Cell with disjoint Label [top] and Value [centered in remaining height]
    private function drawGridCell(
        dc as Graphics.Dc,
        cellCx as Number,
        cellTop as Number,
        cellW as Number,
        cellH as Number,
        label as String,
        valStr as String,
        colors as Array<Number>
    ) as Void {
        var lblFont = Graphics.FONT_XTINY;
        var lblH = dc.getFontHeight(lblFont);
        var safeLbl = truncateToWidth(dc, label, lblFont, cellW - 2);

        dc.setColor(colors[0], Graphics.COLOR_TRANSPARENT);
        dc.drawText(cellCx, cellTop, lblFont, safeLbl, Graphics.TEXT_JUSTIFY_CENTER);

        var valTop = cellTop + lblH;
        var valH = (cellTop + cellH) - valTop;
        if (valH < 10) {
            valH = 10;
        }
        var fontCandidates = [
            Graphics.FONT_NUMBER_MEDIUM,
            Graphics.FONT_NUMBER_MILD,
            Graphics.FONT_LARGE,
            Graphics.FONT_MEDIUM,
            Graphics.FONT_SMALL,
            Graphics.FONT_TINY,
            Graphics.FONT_XTINY
        ] as Array<Graphics.FontDefinition>;
        var valFont = fitFontToBox(dc, valStr, fontCandidates, cellW - 4, valH + 2);
        var safeVal = valStr;
        if (valFont == Graphics.FONT_XTINY) {
            safeVal = truncateToWidth(dc, valStr, valFont, cellW - 2);
        }

        dc.setColor(colors[1], Graphics.COLOR_TRANSPARENT);
        dc.drawText(cellCx, valTop + (valH / 2), valFont, safeVal, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    //! Render a standard Garmin 2x2 Crosshair Data Grid inside [topY..botY] (4 quadrants: TL, TR, BL, BR)
    private function drawGarminGrid2x2(
        dc as Graphics.Dc,
        topY as Number,
        botY as Number,
        labels as Array<String>,
        values as Array<String>,
        labelCols as Array<Number>,
        valCols as Array<Number>
    ) as Void {
        var w = dc.getWidth();
        var h = dc.getHeight();
        var cx = w / 2;
        var midY = topY + ((botY - topY) / 2);
        var lineMargin = (w * 9) / 100;

        // Garmin crosshair grid lines + center accent node
        dc.setPenWidth(1);
        dc.setColor(COL_GRID, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(lineMargin, midY, w - lineMargin, midY);
        dc.drawLine(cx, topY + 3, cx, botY - 3);

        dc.setColor(COL_ACCENT, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(cx, midY, 3);

        // Top Row Quadrants
        var topCellTop = topY + 2;
        var topCellH = midY - topCellTop - 2;
        var topSafeRowW = getSafeWidthAtY(w, h, topCellTop, midY - 2) - 10;
        var topHalfW = (topSafeRowW / 2) - 4;
        var topLeftCx = cx - (topHalfW / 2) - 3;
        var topRightCx = cx + (topHalfW / 2) + 3;

        drawGridCell(dc, topLeftCx, topCellTop, topHalfW, topCellH, labels[0], values[0], [labelCols[0], valCols[0]] as Array<Number>);
        drawGridCell(dc, topRightCx, topCellTop, topHalfW, topCellH, labels[1], values[1], [labelCols[1], valCols[1]] as Array<Number>);

        // Bottom Row Quadrants
        var botCellTop = midY + 2;
        var botCellH = botY - botCellTop - 2;
        var botSafeRowW = getSafeWidthAtY(w, h, botCellTop, botY - 2) - 10;
        var botHalfW = (botSafeRowW / 2) - 4;
        var botLeftCx = cx - (botHalfW / 2) - 3;
        var botRightCx = cx + (botHalfW / 2) + 3;

        drawGridCell(dc, botLeftCx, botCellTop, botHalfW, botCellH, labels[2], values[2], [labelCols[2], valCols[2]] as Array<Number>);
        drawGridCell(dc, botRightCx, botCellTop, botHalfW, botCellH, labels[3], values[3], [labelCols[3], valCols[3]] as Array<Number>);
    }

    //! Right-edge Garmin Vertical Page Carousel Indicator (ported from rower.iq)
    private function drawRightPageCarousel(dc as Graphics.Dc, w as Number, h as Number, totalPages as Number, activePage as Number) as Void {
        if (totalPages <= 1) {
            return;
        }
        var x = w - 8;
        var cy = h / 2;
        var spacing = 11;
        var startY = cy - (((totalPages - 1) * spacing) / 2);

        for (var i = 0; i < totalPages; i++) {
            var y = startY + (i * spacing);
            if (i == activePage) {
                dc.setColor(COL_ACCENT, Graphics.COLOR_TRANSPARENT);
                dc.fillRoundedRectangle(x - 2, y - 4, 5, 9, 2);
            } else {
                dc.setColor(COL_GRID, Graphics.COLOR_TRANSPARENT);
                dc.fillCircle(x, y, 2);
            }
        }
    }

    //! Outer 240-degree Segmented Perimeter Progress Ring (210 deg clockwise to 330 deg)
    private function drawPerimeterProgressRing(dc as Graphics.Dc, w as Number, h as Number, ratio as Float) as Void {
        var minDim = (w < h) ? w : h;
        var r = (minDim / 2) - 3;
        if (r < 50) {
            return;
        }
        var cx = w / 2;
        var cy = h / 2;

        dc.setPenWidth(4);
        dc.setColor(COL_GRID, Graphics.COLOR_TRANSPARENT);
        dc.drawArc(cx, cy, r, Graphics.ARC_CLOCKWISE, 210, 330);

        var clamped = ratio;
        if (clamped < 0.0f) { clamped = 0.0f; }
        if (clamped > 1.0f) { clamped = 1.0f; }

        if (clamped > 0.01f) {
            var sweepDeg = (clamped * 240.0f).toNumber();
            if (sweepDeg < 3) {
                sweepDeg = 3;
            }
            var endDeg = 210 - sweepDeg;
            if (endDeg < 0) {
                endDeg += 360;
            }
            var arcCol = (clamped >= 0.85f) ? COL_GOOD : ((clamped >= 0.40f) ? COL_ACCENT : COL_CYAN);
            dc.setPenWidth(5);
            dc.setColor(arcCol, Graphics.COLOR_TRANSPARENT);
            dc.drawArc(cx, cy, r, Graphics.ARC_CLOCKWISE, 210, endDeg);
        }
        dc.setPenWidth(1);
    }

    private function getBleProtocolTag() as String {
        if (_model.connectionState == RowerDataModel.STATE_CONNECTED_FLUTTER_FTMS) {
            if (_model.isFlutterReceiverReconnecting) {
                return I18n.getText("TAG_MODE2_RECONNECT");
            }
            return I18n.getText("TAG_MODE2_FTMS");
        } else if (_model.connectionState == RowerDataModel.STATE_CONNECTED_WRIST) {
            return I18n.getText("TAG_MODE1_PIN");
        } else if (_model.connectionState == RowerDataModel.STATE_CONNECTED_SMARTROW) {
            return "[SmartRow] " + _model.deviceName;
        } else if (_model.connectionState == RowerDataModel.STATE_CONNECTED_FTMS) {
            return "[FTMS] " + _model.deviceName;
        } else if (_model.connectionState == RowerDataModel.STATE_CONNECTING) {
            return "BLE... " + _model.deviceName;
        } else if (_model.connectionState == RowerDataModel.STATE_SCANNING) {
            return I18n.getText("BLE_SCAN_SHORT");
        }
        return I18n.getText("TAG_MODE1_PIN");
    }

    // =========================================================================
    // MODE 2 : ECRAN D'ATTENTE RECEPTEUR FTMS ROWERRACE (AUTO .FIT)
    // =========================================================================
    private function drawMode2FlutterFtmsWaitScreen(dc as Graphics.Dc, w as Number, h as Number) as Void {
        var cx = w / 2;

        // 1. Badge mode discret BT FTMS en haut (Y ~ 7%..15% h)
        var badgeY = (h * 7) / 100;
        var badgeStr = _model.isFlutterReceiverReconnecting
            ? I18n.getText("TAG_MODE2_RECONNECT")
            : I18n.getText("TAG_MODE2_FTMS");
        var badgeCol = _model.isFlutterReceiverReconnecting ? COL_WARN : COL_CYAN;
        var badgeW = dc.getTextWidthInPixels(badgeStr, Graphics.FONT_XTINY) + 18;
        var badgeH = (h * 10) / 100;
        if (badgeH < 18) { badgeH = 18; }
        dc.setColor(COL_PILL_BG, Graphics.COLOR_TRANSPARENT);
        dc.fillRoundedRectangle(cx - (badgeW / 2), badgeY, badgeW, badgeH, 8);
        dc.setColor(badgeCol, Graphics.COLOR_TRANSPARENT);
        dc.drawRoundedRectangle(cx - (badgeW / 2), badgeY, badgeW, badgeH, 8);
        dc.drawText(cx, badgeY + (badgeH / 2), Graphics.FONT_XTINY, badgeStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        // 2. Titre RowerRace FTMS (Y ~ 22% h)
        var titleY = (h * 22) / 100;
        var titleStr = I18n.getText("MODE2_WAIT_TITLE");
        var titleMaxW = getSafeWidthAtY(w, h, titleY, titleY + 22);
        var titleFont = fitFontToBox(dc, titleStr, [Graphics.FONT_SMALL, Graphics.FONT_TINY, Graphics.FONT_XTINY] as Array<Graphics.FontDefinition>, titleMaxW, 22);
        dc.setColor(COL_PRIMARY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, titleY, titleFont, titleStr, Graphics.TEXT_JUSTIFY_CENTER);

        // 3. Carte d'état centrale (Y ~ 33%..74% h)
        var cardTop = (h * 33) / 100;
        var cardH = (h * 41) / 100;
        var cardW = (w * 84) / 100;
        dc.setColor(COL_PILL_BG, Graphics.COLOR_TRANSPARENT);
        dc.fillRoundedRectangle(cx - (cardW / 2), cardTop, cardW, cardH, 8);
        dc.setColor(badgeCol, Graphics.COLOR_TRANSPARENT);
        dc.drawRoundedRectangle(cx - (cardW / 2), cardTop, cardW, cardH, 8);

        var statusStr = (_flutterLifecycleState == 1)
            ? I18n.getText("MODE2_WAIT_COUNTDOWN")
            : I18n.getText("MODE2_WAIT_READY");
        var statusCol = (_flutterLifecycleState == 1) ? COL_ACCENT : COL_GOOD;
        dc.setColor(statusCol, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, cardTop + (cardH * 16) / 100, Graphics.FONT_TINY, truncateToWidth(dc, statusStr, Graphics.FONT_TINY, cardW - 14), Graphics.TEXT_JUSTIFY_CENTER);

        var distLabel = (_targetDistance > 0) ? (_targetDistance.format("%d") + " m") : "FTMS";
        var hrStr = (_model.heartRate > 0)
            ? (I18n.getText("STATUS_HR_PREFIX") + _model.heartRate.format("%d") + " bpm")
            : (I18n.getText("STATUS_HR_PREFIX") + "--");
        dc.setColor(COL_PRIMARY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, cardTop + (cardH * 48) / 100, Graphics.FONT_SMALL, truncateToWidth(dc, distLabel + "  |  " + hrStr, Graphics.FONT_SMALL, cardW - 14), Graphics.TEXT_JUSTIFY_CENTER);

        var livePreview = (_model.instantPower > 0 || _model.strokeRate > 0.0f)
            ? (_model.instantPower.format("%d") + "W  " + _model.strokeRate.format("%.0f") + " spm")
            : _model.deviceName;
        dc.setColor(COL_MUTED, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, cardTop + (cardH * 78) / 100, Graphics.FONT_XTINY, truncateToWidth(dc, livePreview, Graphics.FONT_XTINY, cardW - 14), Graphics.TEXT_JUSTIFY_CENTER);

        // 4. Pied de page discret (Y ~ 82% h)
        var footY = (h * 82) / 100;
        var footMaxW = getSafeWidthAtY(w, h, footY, footY + 18);
        dc.setColor(COL_MUTED, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, footY, Graphics.FONT_XTINY, truncateToWidth(dc, I18n.getText("MODE2_WAIT_FOOTER"), Graphics.FONT_XTINY, footMaxW), Graphics.TEXT_JUSTIFY_CENTER);
    }

    // =========================================================================
    // G0 : ECRAN D'ACCUEIL / INVITATION ROWERRACE.COM
    // =========================================================================
    private function drawWelcomeScreen(dc as Graphics.Dc, w as Number, h as Number) as Void {
        var cx = w / 2;

        // 1. Statut BLE discret en haut (Y ~ 6%..12% h)
        var bleTag = getBleProtocolTag();
        var topY = (h * 6) / 100;
        var topMaxW = getSafeWidthAtY(w, h, topY, topY + 14);
        dc.setColor(getBleProtocolColor(), Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, topY, Graphics.FONT_XTINY, truncateToWidth(dc, bleTag, Graphics.FONT_XTINY, topMaxW), Graphics.TEXT_JUSTIFY_CENTER);

        // 2. Titre de l'application (Y ~ 15%..23% h)
        var titleY = (h * 15) / 100;
        var titleStr = I18n.getText("WELCOME_TITLE");
        var titleMaxW = getSafeWidthAtY(w, h, titleY, titleY + 22);
        var titleFont = fitFontToBox(dc, titleStr, [Graphics.FONT_MEDIUM, Graphics.FONT_SMALL, Graphics.FONT_TINY] as Array<Graphics.FontDefinition>, titleMaxW, 22);
        dc.setColor(COL_ACCENT, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, titleY, titleFont, titleStr, Graphics.TEXT_JUSTIFY_CENTER);

        // Separateur fin (Y ~ 26% h)
        var divY = (h * 26) / 100;
        var divHalfW = (w * 25) / 100;
        dc.setColor(COL_GRID, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(cx - divHalfW, divY, cx + divHalfW, divY);

        // 3. Carte centrale d'invitation (Y ~ 29%..74% h)
        var cardTop = (h * 29) / 100;
        var cardH = (h * 46) / 100;
        var cardW = (w * 84) / 100;
        dc.setColor(COL_PILL_BG, Graphics.COLOR_TRANSPARENT);
        dc.fillRoundedRectangle(cx - (cardW / 2), cardTop, cardW, cardH, 8);
        dc.setColor(COL_CYAN, Graphics.COLOR_TRANSPARENT);
        dc.drawRoundedRectangle(cx - (cardW / 2), cardTop, cardW, cardH, 8);

        // Ligne 1 : "Connectez-vous sur"
        var line1 = I18n.getText("WELCOME_MSG_1");
        dc.setColor(COL_PRIMARY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, cardTop + (cardH * 6) / 100, Graphics.FONT_XTINY, truncateToWidth(dc, line1, Graphics.FONT_XTINY, cardW - 14), Graphics.TEXT_JUSTIFY_CENTER);

        // Ligne 2 : "rowerrace.com" mis en valeur
        var urlStr = I18n.getText("WELCOME_URL");
        var urlFont = fitFontToBox(dc, urlStr, [Graphics.FONT_MEDIUM, Graphics.FONT_SMALL, Graphics.FONT_TINY] as Array<Graphics.FontDefinition>, cardW - 14, (cardH * 28) / 100);
        dc.setColor(COL_ACCENT, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, cardTop + (cardH * 23) / 100, urlFont, urlStr, Graphics.TEXT_JUSTIFY_CENTER);

        // Ligne 3 : "pour participer"
        var line2 = I18n.getText("WELCOME_MSG_2");
        dc.setColor(COL_PRIMARY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, cardTop + (cardH * 51) / 100, Graphics.FONT_XTINY, truncateToWidth(dc, line2, Graphics.FONT_XTINY, cardW - 14), Graphics.TEXT_JUSTIFY_CENTER);

        // Ligne 4 : "a une course !"
        var line3 = I18n.getText("WELCOME_MSG_3");
        dc.setColor(COL_MUTED, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, cardTop + (cardH * 67) / 100, Graphics.FONT_XTINY, truncateToWidth(dc, line3, Graphics.FONT_XTINY, cardW - 14), Graphics.TEXT_JUSTIFY_CENTER);

        // Ligne 5 : Version de l'application (ex: "v1.5.1")
        var verStr = "v" + WatchUi.loadResource(Rez.Strings.AppVersion).toString();
        dc.setColor(COL_MUTED, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, cardTop + (cardH * 83) / 100, Graphics.FONT_XTINY, truncateToWidth(dc, verStr, Graphics.FONT_XTINY, cardW - 14), Graphics.TEXT_JUSTIFY_CENTER);

        // 4. Bouton CTA en bas (Y ~ 79%..92% h)
        var btnY = (h * 79) / 100;
        var btnH = (h * 13) / 100;
        var btnW = (w * 70) / 100;
        dc.setColor(COL_GOOD, Graphics.COLOR_TRANSPARENT);
        dc.fillRoundedRectangle(cx - (btnW / 2), btnY, btnW, btnH, 6);
        dc.setColor(COL_PRIMARY, Graphics.COLOR_TRANSPARENT);
        dc.drawRoundedRectangle(cx - (btnW / 2), btnY, btnW, btnH, 6);

        var ctaStr = I18n.getText("WELCOME_CTA");
        var ctaFont = fitFontToBox(dc, ctaStr, [Graphics.FONT_SMALL, Graphics.FONT_TINY, Graphics.FONT_XTINY] as Array<Graphics.FontDefinition>, btnW - 10, btnH - 2);
        dc.setColor(COL_BG, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, btnY + (btnH / 2), ctaFont, ctaStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    // =========================================================================
    // G1 : CONNEXION RAMEUR BLE (Ported & Refined from rower.iq PreWorkoutScreen)
    // =========================================================================
    private function drawG1ConnectionScreen(dc as Graphics.Dc, w as Number, h as Number) as Void {
        var cx = w / 2;
        var minDim = (w < h) ? w : h;
        var isConnected = _model.isConnected();

        // 1. Top Status Bar (6%..15% h): Clock | Athlete Login | HR / BLE
        var topY = (h * 6) / 100;
        var clockTime = System.getClockTime();
        var clockStr = clockTime.hour.format("%d") + ":" + clockTime.min.format("%02d");

        dc.setColor(COL_MUTED, Graphics.COLOR_TRANSPARENT);
        dc.drawText((w * 16) / 100, topY, Graphics.FONT_XTINY, clockStr, Graphics.TEXT_JUSTIFY_LEFT);

        var playerTag = I18n.getText("KAYAK_LABEL") + UserManager.getDisplayPseudo();
        var tagMaxW = (w * 48) / 100;
        var tagFont = fitFontToBox(dc, playerTag, [Graphics.FONT_TINY, Graphics.FONT_XTINY] as Array<Graphics.FontDefinition>, tagMaxW, 16);
        dc.setColor(COL_CYAN, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, topY, tagFont, truncateToWidth(dc, playerTag, tagFont, tagMaxW), Graphics.TEXT_JUSTIFY_CENTER);

        if (_model.heartRate > 0) {
            dc.setColor(COL_ALERT, Graphics.COLOR_TRANSPARENT);
            dc.drawText(w - ((w * 16) / 100), topY, Graphics.FONT_XTINY, I18n.getText("STATUS_HR_PREFIX") + _model.heartRate, Graphics.TEXT_JUSTIFY_RIGHT);
        } else {
            dc.setColor(COL_GOOD, Graphics.COLOR_TRANSPARENT);
            dc.drawText(w - ((w * 16) / 100), topY, Graphics.FONT_XTINY, "BLE", Graphics.TEXT_JUSTIFY_RIGHT);
        }

        var divY = (h * 16) / 100;
        dc.setColor(COL_GRID, Graphics.COLOR_TRANSPARENT);
        dc.drawLine((w * 20) / 100, divY, w - ((w * 20) / 100), divY);

        if (!isConnected) {
            // STATE A: SCANNING / CONNECTING RADAR
            var vY = (h * 33) / 100;
            var voyantR = (minDim * 10) / 100;
            var pulsePhase = (System.getTimer() / 300) % 4;

            dc.setColor(COL_CYAN, Graphics.COLOR_TRANSPARENT);
            dc.setPenWidth(3);
            dc.drawCircle(cx, vY, voyantR);

            dc.setPenWidth(2);
            dc.setColor(COL_ACCENT, Graphics.COLOR_TRANSPARENT);
            var sweepStart = pulsePhase * 90;
            dc.drawArc(cx, vY, voyantR + 7, Graphics.ARC_CLOCKWISE, sweepStart, sweepStart + 70);

            var dotCol = (pulsePhase % 2 == 0) ? COL_WARN : COL_CYAN;
            dc.setColor(dotCol, Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(cx, vY, (voyantR * 5) / 10);
            dc.setPenWidth(1);

            // Title row (48..60% h)
            var statusTitle = (_model.connectionState == RowerDataModel.STATE_CONNECTING)
                ? I18n.getText("PRE_CONNECTING")
                : I18n.getText("PRE_SEARCH_TITLE");
            var titleBoxTop = (h * 48) / 100;
            var titleBoxH = (h * 13) / 100;
            var titleMaxW = getSafeWidthAtY(w, h, titleBoxTop, titleBoxTop + titleBoxH);
            var titleFont = fitFontToBox(dc, statusTitle, [Graphics.FONT_SMALL, Graphics.FONT_TINY, Graphics.FONT_XTINY] as Array<Graphics.FontDefinition>, titleMaxW, titleBoxH);
            dc.setColor(COL_PRIMARY, Graphics.COLOR_TRANSPARENT);
            dc.drawText(cx, titleBoxTop + (titleBoxH / 2), titleFont, statusTitle, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

            // Subtitle row (62..72% h)
            var subStr = (_model.connectionState == RowerDataModel.STATE_CONNECTING)
                ? _model.deviceName
                : I18n.getText("PRE_SEARCH_SUB");
            var subTop = (h * 62) / 100;
            var subMaxW = getSafeWidthAtY(w, h, subTop, subTop + ((h * 10) / 100));
            dc.setColor(COL_ACCENT, Graphics.COLOR_TRANSPARENT);
            dc.drawText(cx, subTop, Graphics.FONT_XTINY, truncateToWidth(dc, subStr, Graphics.FONT_XTINY, subMaxW), Graphics.TEXT_JUSTIFY_CENTER);

            // Bottom hint box (76..88% h)
            var hintY = (h * 77) / 100;
            var hintH = (h * 11) / 100;
            var hintW = getSafeWidthAtY(w, h, hintY, hintY + hintH) - 8;
            dc.setColor(COL_GRID, Graphics.COLOR_TRANSPARENT);
            dc.drawRoundedRectangle(cx - (hintW / 2), hintY, hintW, hintH, 6);
            dc.setColor(COL_MUTED, Graphics.COLOR_TRANSPARENT);
            var hintStr = truncateToWidth(dc, I18n.getText("PRE_HINT_WAKE"), Graphics.FONT_XTINY, hintW - 8);
            dc.drawText(cx, hintY + (hintH / 2), Graphics.FONT_XTINY, hintStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        } else {
            // STATE B: ROWER DETECTED / READY (GREEN CHECKMARK + DEVICE CARD + START CTA)
            var vY2 = (h * 27) / 100;
            var r2 = (minDim * 9) / 100;

            dc.setColor(COL_GOOD, Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(cx, vY2, r2);

            dc.setColor(COL_PRIMARY, Graphics.COLOR_TRANSPARENT);
            dc.setPenWidth(3);
            dc.drawLine(cx - 6, vY2, cx - 2, vY2 + 4);
            dc.drawLine(cx - 2, vY2 + 4, cx + 7, vY2 - 5);
            dc.setPenWidth(1);

            // Protocol + Ready Header (38..48% h)
            var protoTag = (_model.connectionState == RowerDataModel.STATE_CONNECTED_WRIST)
                ? I18n.getText("PROTO_WRIST_EST")
                : ((_model.connectionState == RowerDataModel.STATE_CONNECTED_SMARTROW) ? "SMARTROW" : "FTMS");
            var protoStr = I18n.getText("PRE_READY_TITLE") + " (" + protoTag + ")";
            dc.setColor(COL_GOOD, Graphics.COLOR_TRANSPARENT);
            dc.drawText(cx, (h * 39) / 100, Graphics.FONT_XTINY, truncateToWidth(dc, protoStr, Graphics.FONT_XTINY, getSafeWidthAtY(w, h, (h * 39) / 100, (h * 47) / 100)), Graphics.TEXT_JUSTIFY_CENTER);

            // Rower Name Card or Live Data Preview (48..62% h)
            var cardY = (h * 48) / 100;
            var cardH = (h * 14) / 100;
            var cardW = getSafeWidthAtY(w, h, cardY, cardY + cardH) - 12;
            dc.setColor(COL_GOOD, Graphics.COLOR_TRANSPARENT);
            dc.drawRoundedRectangle(cx - (cardW / 2), cardY, cardW, cardH, 6);

            var hasLiveMovement = (_model.instantPower > 0 || _model.strokeRate > 0.0f || _model.instantPace > 0);
            if (hasLiveMovement) {
                var previewStr = _model.instantPower + "W | " + _model.strokeRate.format("%.0f") + " SPM";
                if (_model.instantPace > 0) {
                    var m = _model.instantPace / 60;
                    var s = _model.instantPace % 60;
                    previewStr = previewStr + " | " + m + ":" + s.format("%02d");
                }
                var prevFont = fitFontToBox(dc, previewStr, [Graphics.FONT_SMALL, Graphics.FONT_TINY, Graphics.FONT_XTINY] as Array<Graphics.FontDefinition>, cardW - 10, cardH - 4);
                dc.setColor(COL_GOOD, Graphics.COLOR_TRANSPARENT);
                dc.drawText(cx, cardY + (cardH / 2), prevFont, truncateToWidth(dc, previewStr, prevFont, cardW - 10), Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            } else {
                var devName = (_model.deviceName.length() > 0) ? _model.deviceName : I18n.getText("BLE_ROWER_DEFAULT");
                var nameFont = fitFontToBox(dc, devName, [Graphics.FONT_SMALL, Graphics.FONT_TINY, Graphics.FONT_XTINY] as Array<Graphics.FontDefinition>, cardW - 10, cardH - 4);
                dc.setColor(COL_GOOD, Graphics.COLOR_TRANSPARENT);
                dc.drawText(cx, cardY + (cardH / 2), nameFont, truncateToWidth(dc, devName, nameFont, cardW - 10), Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            }

            // Green START Button (65..79% h)
            var btnY = (h * 65) / 100;
            var btnH = (h * 14) / 100;
            var btnW = getSafeWidthAtY(w, h, btnY, btnY + btnH) - 24;
            dc.setColor(COL_GOOD, COL_GOOD);
            dc.fillRoundedRectangle(cx - (btnW / 2), btnY, btnW, btnH, 8);

            var btnLabel = "> " + I18n.getText("PRE_START_BTN") + " <";
            var btnFont = fitFontToBox(dc, btnLabel, [Graphics.FONT_SMALL, Graphics.FONT_TINY, Graphics.FONT_XTINY] as Array<Graphics.FontDefinition>, btnW - 10, btnH - 4);
            dc.setColor(COL_BG, Graphics.COLOR_TRANSPARENT);
            dc.drawText(cx, btnY + (btnH / 2), btnFont, btnLabel, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

            // Footer prompt (83% h)
            var footY = (h * 83) / 100;
            var footMaxW = getSafeWidthAtY(w, h, footY, footY + 18);
            dc.setColor(COL_MUTED, Graphics.COLOR_TRANSPARENT);
            dc.drawText(cx, footY, Graphics.FONT_XTINY, truncateToWidth(dc, I18n.getText("PRE_START_PROMPT"), Graphics.FONT_XTINY, footMaxW), Graphics.TEXT_JUSTIFY_CENTER);
        }
    }

    // =========================================================================
    // STANDARD GARMIN LIST MENU ENGINE (G2 Menu, Pause, Late Choice, Bots, Auth)
    // =========================================================================
    private function drawGarminMenuScreen(
        dc as Graphics.Dc,
        title as String,
        titleCol as Number,
        subtitle as String,
        items as Array<String>,
        selectedIdx as Number,
        footerText as String
    ) as Void {
        var w = dc.getWidth();
        var h = dc.getHeight();
        var cx = w / 2;

        // Header band (5..19% h)
        var titleY = (h * 5) / 100;
        var titleMaxW = getSafeWidthAtY(w, h, titleY, titleY + 18);
        dc.setColor(titleCol, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, titleY, Graphics.FONT_XTINY, truncateToWidth(dc, title, Graphics.FONT_XTINY, titleMaxW), Graphics.TEXT_JUSTIFY_CENTER);

        if (subtitle.length() > 0) {
            var subY = (h * 12) / 100;
            var subMaxW = getSafeWidthAtY(w, h, subY, subY + 16);
            var subCol = _model.isConnected() ? COL_GOOD : COL_MUTED;
            dc.setColor(subCol, Graphics.COLOR_TRANSPARENT);
            dc.drawText(cx, subY, Graphics.FONT_XTINY, truncateToWidth(dc, subtitle, Graphics.FONT_XTINY, subMaxW), Graphics.TEXT_JUSTIFY_CENTER);
        }

        var divY = (h * 19) / 100;
        dc.setColor(COL_GRID, Graphics.COLOR_TRANSPARENT);
        dc.drawLine((w * 16) / 100, divY, w - ((w * 16) / 100), divY);

        // Body list area (21..81% h)
        var listTop = (h * 21) / 100;
        var listBot = (h * 81) / 100;
        var count = items.size();
        if (count > 0) {
            var slotH = (listBot - listTop) / count;
            var pillH = slotH - 4;
            if (pillH > ((h * 16) / 100)) {
                pillH = (h * 16) / 100;
            }

            for (var i = 0; i < count; i++) {
                var slotCenterY = listTop + (i * slotH) + (slotH / 2);
                var pillTop = slotCenterY - (pillH / 2);
                var safeW = getSafeWidthAtY(w, h, pillTop, pillTop + pillH) - 18;
                var pillLeft = cx - (safeW / 2);
                var isSel = (i == selectedIdx);

                if (isSel) {
                    dc.setColor(COL_PILL_BG, COL_PILL_BG);
                    dc.fillRoundedRectangle(pillLeft, pillTop, safeW, pillH, 6);
                    dc.setColor(COL_ACCENT, Graphics.COLOR_TRANSPARENT);
                    dc.drawRoundedRectangle(pillLeft, pillTop, safeW, pillH, 6);
                }

                var itemFont = fitFontToBox(
                    dc,
                    items[i],
                    [Graphics.FONT_SMALL, Graphics.FONT_TINY, Graphics.FONT_XTINY] as Array<Graphics.FontDefinition>,
                    safeW - 14,
                    pillH - 2
                );
                var itemText = truncateToWidth(dc, items[i], itemFont, safeW - 14);
                dc.setColor(isSel ? COL_PRIMARY : COL_MUTED, Graphics.COLOR_TRANSPARENT);
                dc.drawText(cx, slotCenterY, itemFont, itemText, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            }

            drawRightPageCarousel(dc, w, h, count, selectedIdx);
        }

        // Footer hint (84% h)
        var footY = (h * 84) / 100;
        var footMaxW = getSafeWidthAtY(dc.getWidth(), dc.getHeight(), footY, footY + 16);
        dc.setColor(COL_GRID, Graphics.COLOR_TRANSPARENT);
        dc.drawLine((w * 22) / 100, (h * 82) / 100, w - ((w * 22) / 100), (h * 82) / 100);
        dc.setColor(COL_MUTED, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, footY, Graphics.FONT_XTINY, truncateToWidth(dc, footerText, Graphics.FONT_XTINY, footMaxW), Graphics.TEXT_JUSTIFY_CENTER);
    }

    // =========================================================================
    // SALON PRIVE DETECTE AUTOMATIQUEMENT (CONNEXION EN 1 CLIC)
    // =========================================================================
    private function drawPrivateRoomPromptScreen(dc as Graphics.Dc, w as Number, h as Number) as Void {
        var cx = w / 2;

        // Titre
        var titleY = (h * 6) / 100;
        var titleMaxW = getSafeWidthAtY(w, h, titleY, titleY + 18);
        dc.setColor(COL_ACCENT, Graphics.COLOR_TRANSPARENT);
        dc.drawText(
            cx,
            titleY,
            Graphics.FONT_XTINY,
            truncateToWidth(dc, I18n.getText("PRIVATE_ROOM_DETECTED"), Graphics.FONT_XTINY, titleMaxW),
            Graphics.TEXT_JUSTIFY_CENTER
        );

        // Nom & distance du salon
        var subText = _detectedRoomName;
        if (_detectedRoomDistance > 0) {
            subText = subText + " - " + _detectedRoomDistance.toString() + "m";
        }
        var subY = (h * 14) / 100;
        var subMaxW = getSafeWidthAtY(w, h, subY, subY + 16);
        dc.setColor(COL_MUTED, Graphics.COLOR_TRANSPARENT);
        dc.drawText(
            cx,
            subY,
            Graphics.FONT_XTINY,
            truncateToWidth(dc, subText, Graphics.FONT_XTINY, subMaxW),
            Graphics.TEXT_JUSTIFY_CENTER
        );

        // Code PIN bien lisible
        var pinY = (h * 23) / 100;
        var pinLabel = I18n.getText("PIN_LABEL_PREFIX") + _detectedRoomPin;
        dc.setColor(COL_GOOD, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, pinY, Graphics.FONT_MEDIUM, pinLabel, Graphics.TEXT_JUSTIFY_CENTER);

        // Options : Rejoindre maintenant (0) / Saisir un autre PIN (1)
        var items = [
            I18n.getText("PRIVATE_ROOM_JOIN_NOW"),
            I18n.getText("PRIVATE_ROOM_OTHER_PIN")
        ] as Array<String>;

        var startY = (h * 44) / 100;
        var rowH = (h * 18) / 100;
        var gap = (h * 4) / 100;

        for (var i = 0; i < items.size(); i++) {
            var y = startY + (i * (rowH + gap));
            var safeW = getSafeWidthAtY(w, h, y, y + rowH);
            var boxW = (safeW * 88) / 100;
            var boxX = cx - (boxW / 2);
            var selected = (i == _choiceMenuIndex);

            if (selected) {
                dc.setColor(COL_ACCENT, Graphics.COLOR_TRANSPARENT);
                dc.fillRoundedRectangle(boxX, y, boxW, rowH, 8);
                dc.setColor(COL_BG, Graphics.COLOR_TRANSPARENT);
            } else {
                dc.setColor(COL_GRID, Graphics.COLOR_TRANSPARENT);
                dc.fillRoundedRectangle(boxX, y, boxW, rowH, 8);
                dc.setColor(COL_PRIMARY, Graphics.COLOR_TRANSPARENT);
            }

            var txt = truncateToWidth(dc, items[i], Graphics.FONT_TINY, boxW - 12);
            dc.drawText(cx, y + (rowH / 2), Graphics.FONT_TINY, txt, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        }

        // Pied de page
        var footY = (h * 86) / 100;
        var footMaxW = getSafeWidthAtY(w, h, footY, footY + 14);
        dc.setColor(COL_MUTED, Graphics.COLOR_TRANSPARENT);
        dc.drawText(
            cx,
            footY,
            Graphics.FONT_XTINY,
            truncateToWidth(dc, I18n.getText("PRIVATE_ROOM_PROMPT_FOOTER"), Graphics.FONT_XTINY, footMaxW),
            Graphics.TEXT_JUSTIFY_CENTER
        );
    }

    // =========================================================================
    // COURSE PRIVEE : ATTENTE ACTIVE DE RECEPTION AUTOMATIQUE DU PIN
    // =========================================================================
    private function drawWrappedCenteredText(
        dc as Graphics.Dc,
        cx as Number,
        startY as Number,
        lineH as Number,
        maxW as Number,
        font as Graphics.FontDefinition,
        text as String,
        col as Number,
        maxLines as Number
    ) as Void {
        dc.setColor(col, Graphics.COLOR_TRANSPARENT);
        var remaining = text;
        var lineIdx = 0;
        while (remaining.length() > 0 && lineIdx < maxLines) {
            var y = startY + (lineIdx * lineH);
            if (dc.getTextWidthInPixels(remaining, font) <= maxW || lineIdx == maxLines - 1) {
                dc.drawText(cx, y, font, truncateToWidth(dc, remaining, font, maxW), Graphics.TEXT_JUSTIFY_CENTER);
                break;
            }
            var splitPos = remaining.length();
            var bestSpace = -1;
            for (var i = 1; i < remaining.length(); i++) {
                var sub = remaining.substring(0, i);
                if (sub == null) {
                    break;
                }
                if (dc.getTextWidthInPixels(sub, font) > maxW) {
                    splitPos = i - 1;
                    break;
                }
                if ((remaining.substring(i - 1, i) as String).equals(" ")) {
                    bestSpace = i - 1;
                }
            }
            if (bestSpace > 0) {
                splitPos = bestSpace;
            }
            if (splitPos <= 0) {
                splitPos = 1;
            }
            var lineStr = remaining.substring(0, splitPos);
            if (lineStr != null) {
                dc.drawText(cx, y, font, lineStr, Graphics.TEXT_JUSTIFY_CENTER);
            }
            var nextStart = (bestSpace > 0 && splitPos == bestSpace) ? (splitPos + 1) : splitPos;
            if (nextStart >= remaining.length()) {
                break;
            }
            var nextRem = remaining.substring(nextStart, remaining.length());
            remaining = (nextRem != null) ? nextRem : "";
            lineIdx += 1;
        }
    }

    private function drawPrivateRoomWaitScreen(dc as Graphics.Dc, w as Number, h as Number) as Void {
        var cx = w / 2;
        var minDim = (w < h) ? w : h;

        // 1. Header
        var titleY = (h * 7) / 100;
        var titleMaxW = getSafeWidthAtY(w, h, titleY, titleY + 18);
        dc.setColor(COL_ACCENT, Graphics.COLOR_TRANSPARENT);
        dc.drawText(
            cx,
            titleY,
            Graphics.FONT_XTINY,
            truncateToWidth(dc, I18n.getText("PRIVATE_WAIT_TITLE"), Graphics.FONT_XTINY, titleMaxW),
            Graphics.TEXT_JUSTIFY_CENTER
        );

        // Athlete handle pill
        _userId = UserManager.getDisplayPseudo();
        var userStr = I18n.getText("KAYAK_LABEL") + _userId;
        var pillTop = (h * 15) / 100;
        var pillH = (h * 8) / 100;
        var pillW = getSafeWidthAtY(w, h, pillTop, pillTop + pillH) - 16;
        var pillLeft = cx - (pillW / 2);
        dc.setColor(COL_PILL_BG, COL_PILL_BG);
        dc.fillRoundedRectangle(pillLeft, pillTop, pillW, pillH, 6);
        dc.setColor(COL_CYAN, Graphics.COLOR_TRANSPARENT);
        dc.drawRoundedRectangle(pillLeft, pillTop, pillW, pillH, 6);
        dc.setColor(COL_PRIMARY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, pillTop + (pillH / 2), Graphics.FONT_XTINY, truncateToWidth(dc, userStr, Graphics.FONT_XTINY, pillW - 10), Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        // 2. Animated activity indicator
        var pulseCenterY = (h * 38) / 100;
        var circleR = (minDim * 11) / 100;
        var animPhase = (System.getTimer() / 220) % 6;

        dc.setPenWidth(3);
        dc.setColor(COL_GRID, Graphics.COLOR_TRANSPARENT);
        dc.drawCircle(cx, pulseCenterY, circleR);

        dc.setColor(COL_ACCENT, Graphics.COLOR_TRANSPARENT);
        var arcAngle = animPhase * 60;
        dc.drawArc(cx, pulseCenterY, circleR + 4, Graphics.ARC_CLOCKWISE, arcAngle, arcAngle + 95);

        var coreR = (circleR * 4) / 10 + (animPhase % 3);
        dc.setColor(COL_GOOD, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(cx, pulseCenterY, coreR);
        dc.setPenWidth(1);

        // 3. Wrapped status text
        var msgStartY = (h * 54) / 100;
        var msgLineH = dc.getFontHeight(Graphics.FONT_XTINY) + 2;
        var msgMaxW = getSafeWidthAtY(w, h, msgStartY, msgStartY + (msgLineH * 3)) - 12;
        drawWrappedCenteredText(
            dc,
            cx,
            msgStartY,
            msgLineH,
            msgMaxW,
            Graphics.FONT_XTINY,
            I18n.getText("PRIVATE_WAIT_MSG"),
            COL_PRIMARY,
            3
        );

        // 4. Footer hint
        var footY = (h * 84) / 100;
        dc.setColor(COL_GRID, Graphics.COLOR_TRANSPARENT);
        dc.drawLine((w * 22) / 100, (h * 82) / 100, w - ((w * 22) / 100), (h * 82) / 100);
        dc.setColor(COL_MUTED, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, footY, Graphics.FONT_XTINY, I18n.getText("PRIVATE_WAIT_FOOTER"), Graphics.TEXT_JUSTIFY_CENTER);
    }

    // =========================================================================
    // COURSE PRIVEE : MONTRE NON APPAIREE -> INVITATION APPAIRAGE OU PIN
    // =========================================================================
    private function drawPrivatePairingRequiredScreen(dc as Graphics.Dc, w as Number, h as Number) as Void {
        var items = [
            I18n.getText("PRIVATE_ACTION_PAIR"),
            I18n.getText("PRIVATE_ACTION_PIN")
        ] as Array<String>;
        drawGarminMenuScreen(
            dc,
            I18n.getText("PRIVATE_NOT_PAIRED_TITLE"),
            COL_WARN,
            I18n.getText("PRIVATE_NOT_PAIRED_MSG"),
            items,
            _choiceMenuIndex,
            I18n.getText("NAV_CHOICE_OK")
        );
    }

    // =========================================================================
    // G3 : SAISIE CODE PIN ALPHANUMERIQUE 5 CARACTERES (0..9 + A..Z via UnifiedCodePickerView)
    // =========================================================================
    private function drawG3PinInput(dc as Graphics.Dc, w as Number, h as Number) as Void {
        _roomPinPicker.setScreenTitle(I18n.getText("PICKER_ENTER_CODE"));
        _roomPinPicker.renderToDc(dc, w, h);
    }

    // =========================================================================
    // EN ATTENTE DE VALIDATION PAR L'HÔTE (SALON PRIVÉ)
    // =========================================================================
    private function drawPendingApprovalScreen(dc as Graphics.Dc, w as Number, h as Number) as Void {
        var cx = w / 2;
        var minDim = (w < h) ? w : h;

        // 1. Header (5..14% h)
        dc.setColor(COL_ACCENT, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, (h * 5) / 100, Graphics.FONT_XTINY, I18n.getText("PIN_TITLE"), Graphics.TEXT_JUSTIFY_CENTER);

        // Athlete Login display (11..18% h)
        _userId = UserManager.getDisplayPseudo();
        var userStr = I18n.getText("KAYAK_LABEL") + _userId;
        var pillTop = (h * 11) / 100;
        var pillH = (h * 8) / 100;
        var pillW = getSafeWidthAtY(w, h, pillTop, pillTop + pillH) - 10;
        var pillLeft = cx - (pillW / 2);
        dc.setColor(COL_PILL_BG, COL_PILL_BG);
        dc.fillRoundedRectangle(pillLeft, pillTop, pillW, pillH, 6);
        dc.setColor(COL_CYAN, Graphics.COLOR_TRANSPARENT);
        dc.drawRoundedRectangle(pillLeft, pillTop, pillW, pillH, 6);

        var pFont = fitFontToBox(
            dc,
            userStr,
            [Graphics.FONT_SMALL, Graphics.FONT_TINY, Graphics.FONT_XTINY] as Array<Graphics.FontDefinition>,
            pillW - 8,
            pillH - 2
        );
        dc.setColor(COL_PRIMARY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, pillTop + (pillH / 2), pFont, truncateToWidth(dc, userStr, pFont, pillW - 8), Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        dc.setColor(COL_GRID, Graphics.COLOR_TRANSPARENT);
        dc.drawLine((w * 18) / 100, (h * 20) / 100, w - ((w * 18) / 100), (h * 20) / 100);

        // 2. Animated Pulsing Radar Indicator (22..45% h)
        var pulseCenterY = (h * 34) / 100;
        var circleR = (minDim * 11) / 100;
        var animPhase = (System.getTimer() / 250) % 6;

        dc.setPenWidth(3);
        dc.setColor(COL_GRID, Graphics.COLOR_TRANSPARENT);
        dc.drawCircle(cx, pulseCenterY, circleR);

        dc.setColor(COL_WARN, Graphics.COLOR_TRANSPARENT);
        var arcAngle = animPhase * 60;
        dc.drawArc(cx, pulseCenterY, circleR + 4, Graphics.ARC_CLOCKWISE, arcAngle, arcAngle + 90);

        var coreR = (circleR * 4) / 10 + (animPhase % 3);
        dc.setColor(COL_ACCENT, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(cx, pulseCenterY, coreR);
        dc.setPenWidth(1);

        // 3. Status Title & Subtitle (49..73% h)
        var titleY = (h * 50) / 100;
        dc.setColor(COL_WARN, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, titleY, Graphics.FONT_MEDIUM, I18n.getText("PENDING_TITLE"), Graphics.TEXT_JUSTIFY_CENTER);

        var subY = (h * 64) / 100;
        var subMaxW = getSafeWidthAtY(w, h, subY, subY + 16);
        dc.setColor(COL_PRIMARY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, subY, Graphics.FONT_XTINY, truncateToWidth(dc, I18n.getText("PENDING_SUB"), Graphics.FONT_XTINY, subMaxW), Graphics.TEXT_JUSTIFY_CENTER);

        var hintY = (h * 73) / 100;
        var hintMaxW = getSafeWidthAtY(w, h, hintY, hintY + 16);
        dc.setColor(COL_MUTED, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, hintY, Graphics.FONT_XTINY, truncateToWidth(dc, I18n.getText("PENDING_HINT"), Graphics.FONT_XTINY, hintMaxW), Graphics.TEXT_JUSTIFY_CENTER);

        // 4. Footer hint (85% h)
        var footY = (h * 85) / 100;
        dc.setColor(COL_GRID, Graphics.COLOR_TRANSPARENT);
        dc.drawLine((w * 22) / 100, (h * 83) / 100, w - ((w * 22) / 100), (h * 83) / 100);
        dc.setColor(COL_MUTED, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, footY, Graphics.FONT_XTINY, I18n.getText("NAV_CANCEL"), Graphics.TEXT_JUSTIFY_CENTER);
    }

    // =========================================================================
    // G4 : SALLE D'ATTENTE / LOBBY EN GRILLE GARMIN (1 Hero + Grille 2x2)
    // =========================================================================
    private function drawG4LobbyGrid(dc as Graphics.Dc, w as Number, h as Number) as Void {
        var cx = w / 2;

        // 1. Header (4..18% h)
        var hdrY = (h * 4) / 100;
        var hdrText = (_nextRaceCountdown <= 15) ? I18n.getText("GET_READY") : I18n.getText("LOBBY_TITLE");
        var hdrCol = (_nextRaceCountdown <= 15) ? COL_WARN : COL_ACCENT;
        dc.setColor(hdrCol, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, hdrY, Graphics.FONT_XTINY, truncateToWidth(dc, hdrText, Graphics.FONT_XTINY, getSafeWidthAtY(w, h, hdrY, hdrY + 14)), Graphics.TEXT_JUSTIFY_CENTER);

        _userId = UserManager.getDisplayPseudo();
        var playerText = (_assignedLane > 0)
            ? (I18n.getText("KAYAK_LANE_SHORT") + _assignedLane + " : " + _userId)
            : (I18n.getText("KAYAK_LABEL") + _userId);
        var pillTop = (h * 9) / 100;
        var pillH = (h * 8) / 100;
        var pillW = getSafeWidthAtY(w, h, pillTop, pillTop + pillH) - 10;
        var pillLeft = cx - (pillW / 2);
        var pillCy = pillTop + (pillH / 2);

        dc.setColor(COL_PILL_BG, COL_PILL_BG);
        dc.fillRoundedRectangle(pillLeft, pillTop, pillW, pillH, 6);
        dc.setColor((_nextRaceCountdown <= 15) ? COL_WARN : COL_CYAN, Graphics.COLOR_TRANSPARENT);
        dc.drawRoundedRectangle(pillLeft, pillTop, pillW, pillH, 6);

        var pFont = fitFontToBox(
            dc,
            playerText,
            [Graphics.FONT_SMALL, Graphics.FONT_TINY, Graphics.FONT_XTINY] as Array<Graphics.FontDefinition>,
            pillW - 8,
            pillH - 2
        );
        dc.setColor(COL_PRIMARY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, pillCy, pFont, truncateToWidth(dc, playerText, pFont, pillW - 8), Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        dc.setColor(COL_GRID, Graphics.COLOR_TRANSPARENT);
        dc.drawLine((w * 16) / 100, (h * 18) / 100, w - ((w * 16) / 100), (h * 18) / 100);

        // 2. Hero Countdown / Start Instruction Band (18..42% h)
        var heroTop = (h * 18) / 100;
        var heroH = (h * 24) / 100;
        var heroMaxW = getSafeWidthAtY(w, h, heroTop, heroTop + heroH) - 16;

        // Lorsque le joueur est dans un salon privé, ne pas afficher le compte à rebours de course publique
        // mais afficher l'instruction de départ correspondante au mode de jeu (sauf si un compte à rebours de 15s est actif)
        if (_isPrivateSalon && (_nextRaceCountdown <= 0 || _nextRaceCountdown > 15)) {
            var instructionTitle = I18n.getText("LOBBY_READY_TITLE");
            var instructionSub = I18n.getText("LOBBY_READY_SUB");
            var titleCol = COL_GOOD;

            if (_privateGameMode.equals("solo")) {
                instructionTitle = I18n.getText("LOBBY_SOLO_TITLE");
                instructionSub = I18n.getText("LOBBY_FIRST_STROKE_GO");
                titleCol = COL_CYAN;
            } else if (_privateGameMode.equals("bot_duel")) {
                instructionTitle = I18n.getText("LOBBY_BOT_DUEL_TITLE");
                instructionSub = I18n.getText("LOBBY_FIRST_STROKE_GO");
                titleCol = COL_ACCENT;
            } else if (_privateGameMode.equals("duel_1v1")) {
                if (_connectedPlayers < 2) {
                    instructionTitle = I18n.getText("LOBBY_DUEL_TITLE");
                    instructionSub = I18n.getText("LOBBY_WAIT_OPPONENT");
                    titleCol = COL_WARN;
                } else {
                    instructionTitle = I18n.getText("LOBBY_OPP_READY");
                    instructionSub = I18n.getText("LOBBY_START_SOON");
                    titleCol = COL_GOOD;
                }
            } else if (_privateGameMode.equals("multi")) {
                if (_startMode.equals("scheduled") && _nextRaceCountdown > 0) {
                    instructionTitle = I18n.getText("LOBBY_SCHEDULED_TITLE");
                    titleCol = COL_CYAN;
                    if (_nextRaceCountdown <= 3600) {
                        var min = Math.ceil(_nextRaceCountdown / 60.0).toNumber();
                        instructionSub = I18n.getText("LOBBY_IN_PREFIX") + min + I18n.getText("LOBBY_MIN_AUTO");
                    } else {
                        var hrs = (_nextRaceCountdown / 3600).toNumber();
                        var remM = ((_nextRaceCountdown % 3600) / 60).toNumber();
                        instructionSub = I18n.getText("LOBBY_IN_PREFIX") + hrs + "h" + (remM > 0 ? (" " + remM + "m") : "");
                    }
                } else {
                    instructionTitle = I18n.getText("LOBBY_SALON_TITLE");
                    instructionSub = I18n.getText("LOBBY_WAIT_HOST");
                    titleCol = COL_WARN;
                }
            }

            var fTitle = fitFontToBox(dc, instructionTitle, [Graphics.FONT_MEDIUM, Graphics.FONT_SMALL, Graphics.FONT_TINY] as Array<Graphics.FontDefinition>, heroMaxW, (heroH * 50) / 100);
            var fSub = fitFontToBox(dc, instructionSub, [Graphics.FONT_SMALL, Graphics.FONT_TINY, Graphics.FONT_XTINY] as Array<Graphics.FontDefinition>, heroMaxW, (heroH * 40) / 100);

            dc.setColor(titleCol, Graphics.COLOR_TRANSPARENT);
            dc.drawText(cx, heroTop + (heroH * 25) / 100, fTitle, truncateToWidth(dc, instructionTitle, fTitle, heroMaxW), Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

            dc.setColor(COL_PRIMARY, Graphics.COLOR_TRANSPARENT);
            dc.drawText(cx, heroTop + (heroH * 75) / 100, fSub, truncateToWidth(dc, instructionSub, fSub, heroMaxW), Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        } else {
            var timeStr = _model.formatTime(_nextRaceCountdown);
            var heroFont = fitFontToBox(
                dc,
                timeStr,
                [Graphics.FONT_NUMBER_MEDIUM, Graphics.FONT_NUMBER_MILD, Graphics.FONT_LARGE, Graphics.FONT_MEDIUM] as Array<Graphics.FontDefinition>,
                heroMaxW,
                heroH
            );
            dc.setColor((_nextRaceCountdown <= 15) ? COL_WARN : COL_PRIMARY, Graphics.COLOR_TRANSPARENT);
            dc.drawText(cx, heroTop + (heroH / 2), heroFont, timeStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        }

        // 3. Garmin 2x2 Lobby & Career Stats Grid (43..81% h)
        var gTop = (h * 43) / 100;
        var gBot = (h * 81) / 100;
        dc.setColor(COL_GRID, Graphics.COLOR_TRANSPARENT);
        dc.drawLine((w * 10) / 100, gTop, w - ((w * 10) / 100), gTop);

        var racersStr = _hasBotsEnabled ? ("" + _connectedPlayers + "+B") : ("" + _connectedPlayers);
        if (_isPrivateSalon) {
            if (_privateGameMode.equals("solo")) {
                racersStr = I18n.getText("LOBBY_RACERS_SOLO");
            } else if (_privateGameMode.equals("bot_duel")) {
                racersStr = I18n.getText("LOBBY_RACERS_BOT");
            } else if (_privateGameMode.equals("duel_1v1")) {
                racersStr = "" + _connectedPlayers + "/2";
            } else {
                racersStr = "" + _connectedPlayers;
            }
        }
        var targetStr = "" + _targetDistance;
        var rankPtsStr = (_userPoints > 0)
            ? ("#" + _userGeneralRank + " / " + _userPoints + "p")
            : ("#" + _userGeneralRank + "/" + _userTotalPlayers);
        var lastPart = (_userLastRank > 0) ? ("#" + _userLastRank) : "--";
        var bestPart = (_userBestRank > 0) ? ("#" + _userBestRank) : "--";
        var lastBestStr = lastPart + " / " + bestPart;

        drawGarminGrid2x2(
            dc, gTop, gBot,
            [I18n.getText("CELL_RACERS"), I18n.getText("CELL_TARGET"), I18n.getText("CELL_RANK_PTS"), I18n.getText("CELL_LAST_BEST")] as Array<String>,
            [racersStr, targetStr, rankPtsStr, lastBestStr] as Array<String>,
            [COL_GOOD, COL_CYAN, COL_ACCENT, COL_WARN] as Array<Number>,
            [COL_PRIMARY, COL_PRIMARY, COL_PRIMARY, COL_PRIMARY] as Array<Number>
        );

        // 4. Footer (83..95% h)
        dc.setColor(COL_GRID, Graphics.COLOR_TRANSPARENT);
        dc.drawLine((w * 20) / 100, (h * 82) / 100, w - ((w * 20) / 100), (h * 82) / 100);

        var footY = (h * 84) / 100;
        var footText = I18n.getText("AUTO_START_AT_ZERO");
        if (_waitingStatusMessage != null && (_waitingStatusMessage as String).length() > 0) {
            footText = _waitingStatusMessage as String;
        }
        dc.setColor(COL_MUTED, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, footY, Graphics.FONT_XTINY, truncateToWidth(dc, footText, Graphics.FONT_XTINY, getSafeWidthAtY(w, h, footY, footY + 16)), Graphics.TEXT_JUSTIFY_CENTER);
    }

    // =========================================================================
    // G5 : DECOMPTE SYNCHRONE 5 SECONDES (Chiffre pur dans FONT_NUMBER_*)
    // =========================================================================
    private function drawG5Countdown(dc as Graphics.Dc, w as Number, h as Number) as Void {
        var cx = w / 2;
        var cy = h / 2;
        var minDim = (w < h) ? w : h;

        // Alert bezel ring
        dc.setPenWidth(6);
        dc.setColor(COL_ALERT, Graphics.COLOR_TRANSPARENT);
        dc.drawCircle(cx, cy, (minDim / 2) - 4);
        dc.setPenWidth(1);

        var topY = (h * 14) / 100;
        dc.setColor(COL_WARN, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, topY, Graphics.FONT_SMALL, truncateToWidth(dc, I18n.getText("COUNTDOWN_TITLE"), Graphics.FONT_SMALL, getSafeWidthAtY(w, h, topY, topY + 24)), Graphics.TEXT_JUSTIFY_CENTER);

        // Pure numeric string so FONT_NUMBER_THAI_HOT / FONT_NUMBER_HOT renders cleanly on all watches
        var numStr = _countdown5sValue.toString();
        var numBoxH = (h * 46) / 100;
        var numFont = fitFontToBox(
            dc,
            numStr,
            [Graphics.FONT_NUMBER_THAI_HOT, Graphics.FONT_NUMBER_HOT, Graphics.FONT_NUMBER_MEDIUM, Graphics.FONT_LARGE] as Array<Graphics.FontDefinition>,
            (w * 60) / 100,
            numBoxH
        );
        dc.setColor(COL_ACCENT, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, cy, numFont, numStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        var botY = (h * 79) / 100;
        dc.setColor(COL_PRIMARY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, botY, Graphics.FONT_XTINY, truncateToWidth(dc, I18n.getText("COUNTDOWN_HOLD"), Graphics.FONT_XTINY, getSafeWidthAtY(w, h, botY, botY + 18)), Graphics.TEXT_JUSTIFY_CENTER);
    }

    // =========================================================================
    // G6 / G7 : COCKPIT DE COURSE EN GRILLE GARMIN (2 PAGES + ARC PERIMETRIQUE)
    // =========================================================================
    private function drawG6RacingCockpit(dc as Graphics.Dc, w as Number, h as Number) as Void {
        var cx = w / 2;

        // 1. Outer 240 deg Perimeter Progress Ring
        drawPerimeterProgressRing(dc, w, h, _progressPercent);

        // 2. Top Sport Header Band (5..18% h): REC Dot + Rank/Mode + Chrono
        var hdrTop = (h * 5) / 100;
        var hdrBot = (h * 17) / 100;
        var hdrCy = hdrTop + ((hdrBot - hdrTop) / 2);
        var hdrMaxW = getSafeWidthAtY(w, h, hdrTop, hdrBot) - 18;

        var modePrefix = "P" + _currentRank + "/" + _totalRacers;
        var dotColor = COL_GOOD;
        if (_model.isFlutterFtmsMode()) {
            if (_model.isFlutterReceiverReconnecting) {
                modePrefix = "BT..";
                dotColor = COL_WARN;
            } else {
                modePrefix = (_currentRank > 0 && !_raceMode.equals("solo"))
                    ? ("BT P" + _currentRank)
                    : "BT FTMS";
                dotColor = COL_CYAN;
            }
        } else if (_model.isWristMode()) {
            modePrefix = _raceMode.equals("solo")
                ? "PIN"
                : ("PIN P" + _currentRank);
        } else if (_raceMode.equals("solo")) {
            modePrefix = "SOLO";
        } else if (_isLateJoiner) {
            modePrefix = I18n.getText("RACE_LATE_PREFIX") + _currentRank;
        }
        var remSec = _gameRemainingSeconds;
        if (_model.elapsedTime > 0 && remSec > _model.elapsedTime) {
            remSec = remSec - _model.elapsedTime;
        }
        if (remSec < 0) { remSec = 0; }
        var headerStr = _model.isFlutterFtmsMode()
            ? (modePrefix + "  " + _model.formatTime(_model.elapsedTime))
            : (modePrefix + "  " + _model.formatTime(_model.elapsedTime) + "  " + _model.formatTime(remSec));
        var hdrFont = fitFontToBox(dc, headerStr, [Graphics.FONT_SMALL, Graphics.FONT_TINY, Graphics.FONT_XTINY] as Array<Graphics.FontDefinition>, hdrMaxW, hdrBot - hdrTop);

        var textW = dc.getTextWidthInPixels(headerStr, hdrFont);
        var dotX = cx - (textW / 2) - 8;
        dc.setColor(dotColor, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(dotX, hdrCy, 4);

        dc.setColor(COL_PRIMARY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, hdrCy, hdrFont, headerStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        var divTopY = (h * 18) / 100;
        var divBotY = (h * 82) / 100;
        dc.setColor(COL_GRID, Graphics.COLOR_TRANSPARENT);
        dc.drawLine((w * 15) / 100, divTopY, w - ((w * 15) / 100), divTopY);

        // 3. Central 2x2 Garmin Data Grid (18..82% h)
        var tlData = RaceDataFieldManager.getSlotRenderData(RaceDataFieldManager.getFieldId(_racePage, RaceDataFieldManager.SLOT_TOP_LEFT), _model, self);
        var trData = RaceDataFieldManager.getSlotRenderData(RaceDataFieldManager.getFieldId(_racePage, RaceDataFieldManager.SLOT_TOP_RIGHT), _model, self);
        var blData = RaceDataFieldManager.getSlotRenderData(RaceDataFieldManager.getFieldId(_racePage, RaceDataFieldManager.SLOT_BOTTOM_LEFT), _model, self);
        var brData = RaceDataFieldManager.getSlotRenderData(RaceDataFieldManager.getFieldId(_racePage, RaceDataFieldManager.SLOT_BOTTOM_RIGHT), _model, self);

        drawGarminGrid2x2(
            dc, divTopY, divBotY,
            [tlData[0] as String, trData[0] as String, blData[0] as String, brData[0] as String] as Array<String>,
            [tlData[1] as String, trData[1] as String, blData[1] as String, brData[1] as String] as Array<String>,
            [tlData[2] as Number, trData[2] as Number, blData[2] as Number, brData[2] as Number] as Array<Number>,
            [tlData[3] as Number, trData[3] as Number, blData[3] as Number, brData[3] as Number] as Array<Number>
        );

        // 4. Bottom Compact Telemetry Pill (82..94% h)
        dc.setColor(COL_GRID, Graphics.COLOR_TRANSPARENT);
        dc.drawLine((w * 20) / 100, divBotY, w - ((w * 20) / 100), divBotY);

        var footTop = (h * 83) / 100;
        var footBot = (h * 94) / 100;
        var footMaxW = getSafeWidthAtY(w, h, footTop, footBot) - 6;
        var footStr = RaceDataFieldManager.getFooterString(_racePage, _model, self);
        dc.setColor(COL_MUTED, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, footTop + ((footBot - footTop) / 2), Graphics.FONT_XTINY, truncateToWidth(dc, footStr, Graphics.FONT_XTINY, footMaxW), Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        // 5. Right-Edge Vertical Garmin Page Carousel (2 pages)
        drawRightPageCarousel(dc, w, h, 2, _racePage);
    }

    // =========================================================================
    // G8 : LIGNE D'ARRIVEE & PODIUM (2 Pages navigables UP/DOWN)
    // =========================================================================
    private function drawG8Finished(dc as Graphics.Dc, w as Number, h as Number) as Void {
        var cx = w / 2;

        drawPerimeterProgressRing(dc, w, h, 1.0f);

        if (_finishPage == 0) {
            // Page 1: Finish Rank Header + 2x2 Summary Grid
            var hdrY = (h * 5) / 100;
            var rankTag = _raceMode.equals("solo") ? "SOLO" : ("#" + _finalRank);
            var medalStr = "";
            var titleCol = COL_ACCENT;
            if (!_raceMode.equals("solo")) {
                if (_finalRank == 1) {
                    medalStr = "  " + I18n.getText("MEDAL_GOLD");
                    titleCol = COL_ACCENT;
                } else if (_finalRank == 2) {
                    medalStr = "  " + I18n.getText("MEDAL_SILVER");
                    titleCol = COL_PRIMARY;
                } else if (_finalRank == 3) {
                    medalStr = "  " + I18n.getText("MEDAL_BRONZE");
                    titleCol = COL_WARN;
                }
            }
            var titleStr = "";
            if (_isAbandoned) {
                titleStr = I18n.getText("FINISH_ABANDONED");
                titleCol = COL_WARN;
            } else {
                titleStr = I18n.getText("FINISH_BRAVO") + " " + rankTag + medalStr;
            }
            dc.setColor(titleCol, Graphics.COLOR_TRANSPARENT);
            dc.drawText(cx, hdrY, Graphics.FONT_SMALL, truncateToWidth(dc, titleStr, Graphics.FONT_SMALL, getSafeWidthAtY(w, h, hdrY, hdrY + 22)), Graphics.TEXT_JUSTIFY_CENTER);

            var gTop = (h * 19) / 100;
            var gBot = (h * 81) / 100;
            dc.setColor(COL_GRID, Graphics.COLOR_TRANSPARENT);
            dc.drawLine((w * 15) / 100, gTop, w - ((w * 15) / 100), gTop);

            var distVal = ((_netDistance > 0) ? _netDistance : _model.totalDistance).format("%d");
            var timeVal = _model.formatTime(_model.elapsedTime);
            var avgPaceVal = _model.formatPace(_model.getEffectiveAvgPace(_model.elapsedTime));
            var avgWattsVal = _model.avgPower.format("%d");

            drawGarminGrid2x2(
                dc, gTop, gBot,
                [I18n.getText("CELL_TIME"), I18n.getText("GRID_DIST"), I18n.getText("GRID_AVG_PACE"), I18n.getText("GRID_AVG_POWER")] as Array<String>,
                [timeVal, distVal, avgPaceVal, avgWattsVal] as Array<String>,
                [COL_GOOD, COL_CYAN, COL_ACCENT, COL_WARN] as Array<Number>,
                [COL_PRIMARY, COL_PRIMARY, COL_PRIMARY, COL_PRIMARY] as Array<Number>
            );
        } else {
            // Page 2: Official Top 3 Podium Rows
            var pHdrY = (h * 7) / 100;
            dc.setColor(COL_ACCENT, Graphics.COLOR_TRANSPARENT);
            dc.drawText(cx, pHdrY, Graphics.FONT_XTINY, truncateToWidth(dc, I18n.getText("PODIUM_TITLE"), Graphics.FONT_XTINY, getSafeWidthAtY(w, h, pHdrY, pHdrY + 18)), Graphics.TEXT_JUSTIFY_CENTER);

            dc.setColor(COL_GRID, Graphics.COLOR_TRANSPARENT);
            dc.drawLine((w * 16) / 100, (h * 18) / 100, w - ((w * 16) / 100), (h * 18) / 100);

            if (_top3Podium.size() == 0) {
                dc.setColor(COL_MUTED, Graphics.COLOR_TRANSPARENT);
                dc.drawText(cx, h / 2, Graphics.FONT_XTINY, truncateToWidth(dc, I18n.getText("PODIUM_EMPTY"), Graphics.FONT_XTINY, w - 32), Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            } else {
                var listTop = (h * 21) / 100;
                var rowH = (h * 19) / 100;
                for (var i = 0; i < _top3Podium.size() && i < 3; i++) {
                    var entry = _top3Podium[i];
                    var rTop = listTop + (i * rowH);
                    var rW = getSafeWidthAtY(w, h, rTop, rTop + rowH - 4) - 16;
                    var rLeft = cx - (rW / 2);

                    dc.setColor(COL_GRID, Graphics.COLOR_TRANSPARENT);
                    dc.drawRoundedRectangle(rLeft, rTop, rW, rowH - 4, 6);

                    var pName = (entry.hasKey("userName") && entry.get("userName") != null)
                        ? entry.get("userName").toString()
                        : ((entry.hasKey("name") && entry.get("name") != null) ? entry.get("name").toString() : I18n.getText("PODIUM_DEFAULT_RACER"));
                    var pCol = (i == 0) ? COL_ACCENT : ((i == 1) ? COL_PRIMARY : COL_WARN);
                    var medalTag = (i == 0) ? (" " + I18n.getText("MEDAL_GOLD")) : ((i == 1) ? (" " + I18n.getText("MEDAL_SILVER")) : (" " + I18n.getText("MEDAL_BRONZE")));
                    var rowLabel = "#" + (i + 1) + " " + pName + medalTag;
                    dc.setColor(pCol, Graphics.COLOR_TRANSPARENT);
                    dc.drawText(cx, rTop + ((rowH - 4) / 2), Graphics.FONT_SMALL, truncateToWidth(dc, rowLabel, Graphics.FONT_SMALL, rW - 12), Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
                }
            }
        }

        var footY = (h * 84) / 100;
        dc.setColor(COL_GRID, Graphics.COLOR_TRANSPARENT);
        dc.drawLine((w * 20) / 100, (h * 82) / 100, w - ((w * 20) / 100), (h * 82) / 100);
        var footText = I18n.getText("FINISH_FOOTER");
        var footCol = COL_MUTED;
        if (_postRacePauseSec > 0) {
            var minP = _postRacePauseSec / 60;
            var secP = _postRacePauseSec % 60;
            var secStr = (secP < 10) ? ("0" + secP) : secP.toString();
            footText = I18n.getText("POST_RACE_PAUSE_LABEL") + minP + ":" + secStr;
            footCol = COL_ACCENT;
        }
        dc.setColor(footCol, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, footY, Graphics.FONT_XTINY, truncateToWidth(dc, footText, Graphics.FONT_XTINY, getSafeWidthAtY(w, h, footY, footY + 16)), Graphics.TEXT_JUSTIFY_CENTER);

        drawRightPageCarousel(dc, w, h, 2, _finishPage);
    }

    // =========================================================================
    // G9 : HISTORIQUE LOCAL EN LIGNES DE GRILLE GARMIN
    // =========================================================================
    private function drawG9History(dc as Graphics.Dc, w as Number, h as Number) as Void {
        var cx = w / 2;

        var hdrY = (h * 7) / 100;
        dc.setColor(COL_ACCENT, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, hdrY, Graphics.FONT_XTINY, truncateToWidth(dc, I18n.getText("HIST_TITLE"), Graphics.FONT_XTINY, getSafeWidthAtY(w, h, hdrY, hdrY + 16)), Graphics.TEXT_JUSTIFY_CENTER);

        dc.setColor(COL_GRID, Graphics.COLOR_TRANSPARENT);
        dc.drawLine((w * 16) / 100, (h * 18) / 100, w - ((w * 16) / 100), (h * 18) / 100);

        var historyList = [] as Array<Dictionary>;
        try {
            var raw = Storage.getValue("local_race_history");
            if (raw != null && raw instanceof Array) {
                historyList = raw as Array<Dictionary>;
            }
        } catch (ex) {
        }

        if (historyList.size() == 0) {
            dc.setColor(COL_MUTED, Graphics.COLOR_TRANSPARENT);
            dc.drawText(cx, h / 2, Graphics.FONT_XTINY, truncateToWidth(dc, I18n.getText("HIST_EMPTY"), Graphics.FONT_XTINY, w - 30), Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        } else {
            var listTop = (h * 20) / 100;
            var rowH = (h * 20) / 100;
            var count = historyList.size();
            var shown = 0;
            // Show up to 3 most recent sessions first
            for (var idx = count - 1; idx >= 0 && shown < 3; idx--) {
                var item = historyList[idx];
                var rTop = listTop + (shown * rowH);
                var rW = getSafeWidthAtY(w, h, rTop, rTop + rowH - 3) - 14;
                var rLeft = cx - (rW / 2);

                dc.setColor(COL_GRID, Graphics.COLOR_TRANSPARENT);
                dc.drawRoundedRectangle(rLeft, rTop, rW, rowH - 4, 5);

                var dist = (item.hasKey("distance") && item.get("distance") != null) ? (item.get("distance") as Number) : 0;
                var rk = (item.hasKey("rank") && item.get("rank") != null) ? (item.get("rank") as Number) : 1;
                var tSec = (item.hasKey("timeSec") && item.get("timeSec") != null) ? (item.get("timeSec") as Number) : 0;
                var rowStr = "#" + rk + "  " + dist + "m  |  " + _model.formatTime(tSec);

                var rFont = fitFontToBox(dc, rowStr, [Graphics.FONT_SMALL, Graphics.FONT_TINY, Graphics.FONT_XTINY] as Array<Graphics.FontDefinition>, rW - 10, rowH - 6);
                dc.setColor(COL_PRIMARY, Graphics.COLOR_TRANSPARENT);
                dc.drawText(cx, rTop + ((rowH - 4) / 2), rFont, truncateToWidth(dc, rowStr, rFont, rW - 10), Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
                shown += 1;
            }
        }

        var footY = (h * 84) / 100;
        dc.setColor(COL_GRID, Graphics.COLOR_TRANSPARENT);
        dc.drawLine((w * 20) / 100, (h * 82) / 100, w - ((w * 20) / 100), (h * 82) / 100);
        dc.setColor(COL_MUTED, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, footY, Graphics.FONT_XTINY, truncateToWidth(dc, I18n.getText("HIST_FOOTER"), Graphics.FONT_XTINY, getSafeWidthAtY(w, h, footY, footY + 16)), Graphics.TEXT_JUSTIFY_CENTER);
    }

    // =========================================================================
    // ECRAN DE SAISIE DU CODE D'APPAIRAGE (6 CARACTERES via UnifiedCodePickerView)
    // =========================================================================
    private function drawPairingInput(dc as Graphics.Dc, w as Number, h as Number) as Void {
        _pairingPicker.setScreenTitle(I18n.getText("PICKER_ENTER_CODE"));
        _pairingPicker.renderToDc(dc, w, h);
    }

    // =========================================================================
    // SECTION 6 : MENU "MON PROFIL & IDENTIFIANT" SUR LA MONTRE GARMIN
    // =========================================================================
    private function drawPairingStatus(dc as Graphics.Dc, w as Number, h as Number) as Void {
        var cx = w / 2;
        var isGuest = UserManager.isGuestSession();

        var titleY = (h * 6) / 100;
        dc.setColor(COL_ACCENT, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, titleY, Graphics.FONT_XTINY, truncateToWidth(dc, I18n.getText("MENU_PROFILE"), Graphics.FONT_XTINY, w - 36), Graphics.TEXT_JUSTIFY_CENTER);

        var divY = (h * 16) / 100;
        dc.setColor(COL_GRID, Graphics.COLOR_TRANSPARENT);
        dc.drawLine((w * 16) / 100, divY, w - ((w * 16) / 100), divY);

        var cardTop = (h * 18) / 100;
        var cardH = (h * 24) / 100;
        var cardW = (w * 84) / 100;
        dc.setColor(COL_PILL_BG, COL_PILL_BG);
        dc.fillRoundedRectangle(cx - (cardW / 2), cardTop, cardW, cardH, 8);
        dc.setColor(isGuest ? COL_WARN : COL_GOOD, Graphics.COLOR_TRANSPARENT);
        dc.drawRoundedRectangle(cx - (cardW / 2), cardTop, cardW, cardH, 8);

        var kayakLabel = I18n.getText("KAYAK_LABEL") + UserManager.getDisplayPseudo();
        var kFont = fitFontToBox(
            dc,
            kayakLabel,
            [Graphics.FONT_SMALL, Graphics.FONT_TINY, Graphics.FONT_XTINY] as Array<Graphics.FontDefinition>,
            cardW - 12,
            (cardH * 48) / 100
        );
        dc.setColor(COL_PRIMARY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, cardTop + ((cardH * 32) / 100), kFont, truncateToWidth(dc, kayakLabel, kFont, cardW - 12), Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        var syncInfo = isGuest ? I18n.getText("PROFILE_GUEST_MODE") : I18n.getText("PROFILE_SYNCED_WEB");
        dc.setColor(COL_CYAN, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, cardTop + ((cardH * 75) / 100), Graphics.FONT_XTINY, truncateToWidth(dc, syncInfo, Graphics.FONT_XTINY, cardW - 12), Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        // Menu options :
        // 0 = Modifier pseudo (avec espace)
        // 1 = Réinitialiser / Dissocier
        // 2 = Retour au menu
        var editOpt = I18n.getText("PROFILE_EDIT_PSEUDO");
        var optItems = [
            editOpt,
            I18n.getText("PROFILE_RESET_UNLINK"),
            I18n.getText("PROFILE_BACK_MENU")
        ] as Array<String>;

        var optTop = (h * 44) / 100;
        var optH = (h * 11) / 100;
        var optW = (w * 80) / 100;

        for (var i = 0; i < 3; i++) {
            var oy = optTop + i * (optH + 3);
            var isSel = (i == _pairingStatusMenuIndex);

            if (isSel) {
                var bgCol = (i == 1) ? COL_WARN : COL_PILL_BG;
                dc.setColor(bgCol, bgCol);
                dc.fillRoundedRectangle(cx - (optW / 2), oy, optW, optH, 6);
                dc.setColor(COL_PRIMARY, Graphics.COLOR_TRANSPARENT);
                dc.drawText(cx, oy + (optH / 2), Graphics.FONT_XTINY, truncateToWidth(dc, optItems[i], Graphics.FONT_XTINY, optW - 10), Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            } else {
                dc.setColor(COL_GRID, Graphics.COLOR_TRANSPARENT);
                dc.drawRoundedRectangle(cx - (optW / 2), oy, optW, optH, 6);
                dc.setColor(COL_MUTED, Graphics.COLOR_TRANSPARENT);
                dc.drawText(cx, oy + (optH / 2), Graphics.FONT_XTINY, truncateToWidth(dc, optItems[i], Graphics.FONT_XTINY, optW - 10), Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            }
        }

        var footY = (h * 86) / 100;
        dc.setColor(COL_MUTED, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, footY, Graphics.FONT_XTINY, truncateToWidth(dc, I18n.getText("MENU_FOOTER"), Graphics.FONT_XTINY, w - 30), Graphics.TEXT_JUSTIFY_CENTER);
    }

    // =========================================================================
    // ECRAN RESULTAT APPAIRAGE (SUCCES OU ERREUR)
    // =========================================================================
    private function drawPairingResult(dc as Graphics.Dc, w as Number, h as Number) as Void {
        var cx = w / 2;

        var iconCol = _pairingSuccess ? COL_GOOD : COL_ALERT;
        var titleCol = _pairingSuccess ? COL_GOOD : COL_WARN;

        var titleY = (h * 12) / 100;
        dc.setColor(titleCol, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, titleY, Graphics.FONT_XTINY, _pairingSuccess ? I18n.getText("PAIR_WELCOME_TITLE") : I18n.getText("PAIR_ERROR"), Graphics.TEXT_JUSTIFY_CENTER);

        var cardTop = (h * 24) / 100;
        var cardH = (h * 44) / 100;
        var cardW = (w * 80) / 100;
        dc.setColor(COL_PILL_BG, COL_PILL_BG);
        dc.fillRoundedRectangle(cx - (cardW / 2), cardTop, cardW, cardH, 8);
        dc.setColor(iconCol, Graphics.COLOR_TRANSPARENT);
        dc.drawRoundedRectangle(cx - (cardW / 2), cardTop, cardW, cardH, 8);

        // Icon
        dc.setColor(iconCol, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, cardTop + (cardH / 3), Graphics.FONT_LARGE, _pairingSuccess ? "OK" : "X", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        // Message
        dc.setColor(COL_PRIMARY, Graphics.COLOR_TRANSPARENT);
        var msgFont = fitFontToBox(dc, _pairingResultMessage, [Graphics.FONT_SMALL, Graphics.FONT_TINY, Graphics.FONT_XTINY] as Array<Graphics.FontDefinition>, cardW - 14, 30);
        dc.drawText(cx, cardTop + ((cardH * 72) / 100), msgFont, truncateToWidth(dc, _pairingResultMessage, msgFont, cardW - 14), Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        var footDivY = (h * 78) / 100;
        dc.setColor(COL_GRID, Graphics.COLOR_TRANSPARENT);
        dc.drawLine((w * 20) / 100, footDivY, w - ((w * 20) / 100), footDivY);

        var footY = (h * 84) / 100;
        dc.setColor(COL_MUTED, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, footY, Graphics.FONT_XTINY, truncateToWidth(dc, I18n.getText("NAV_CONTINUE"), Graphics.FONT_XTINY, w - 30), Graphics.TEXT_JUSTIFY_CENTER);
    }

    // =========================================================================
    // PROPORTIONAL WARNING BANNER & FULL-SCREEN FLASHING ANTI-CHEAT OVERLAY
    // =========================================================================
    private function drawWarningBanner(dc as Graphics.Dc, w as Number, h as Number, text as String) as Void {
        var cx = w / 2;
        var cy = h / 2;

        // Section 5.2 & 5.3 : Alerte visuelle plein écran clignotante si faux départ ou départ raté
        if (_falseStartLocked) {
            var flashPhase = (System.getTimer() / 350) % 2;
            var bgCol = (flashPhase == 0) ? COL_ALERT : COL_BG;
            var fgCol = (flashPhase == 0) ? COL_PRIMARY : COL_ALERT;
            var subCol = (flashPhase == 0) ? COL_ACCENT : COL_WARN;

            dc.setColor(bgCol, bgCol);
            dc.clear();
            dc.setPenWidth(5);
            dc.setColor(COL_ALERT, Graphics.COLOR_TRANSPARENT);
            var minDim = (w < h) ? w : h;
            dc.drawCircle(cx, cy, (minDim / 2) - 4);
            dc.setPenWidth(1);

            if (text.find(" - ") != null) {
                var sepIdx = text.find(" - ");
                var l1 = text.substring(0, sepIdx);
                var l2 = text.substring(sepIdx + 3, text.length());
                dc.setColor(fgCol, Graphics.COLOR_TRANSPARENT);
                dc.drawText(cx, (h * 38) / 100, Graphics.FONT_SMALL, truncateToWidth(dc, l1, Graphics.FONT_SMALL, w - 24), Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
                dc.setColor(subCol, Graphics.COLOR_TRANSPARENT);
                dc.drawText(cx, (h * 60) / 100, Graphics.FONT_XTINY, truncateToWidth(dc, l2, Graphics.FONT_XTINY, w - 24), Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            } else if (text.find(" ! ") != null) {
                var sepIdx2 = text.find(" ! ");
                var p1 = text.substring(0, sepIdx2 + 2);
                var p2 = text.substring(sepIdx2 + 3, text.length());
                dc.setColor(fgCol, Graphics.COLOR_TRANSPARENT);
                dc.drawText(cx, (h * 38) / 100, Graphics.FONT_SMALL, truncateToWidth(dc, p1, Graphics.FONT_SMALL, w - 24), Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
                dc.setColor(subCol, Graphics.COLOR_TRANSPARENT);
                dc.drawText(cx, (h * 60) / 100, Graphics.FONT_XTINY, truncateToWidth(dc, p2, Graphics.FONT_XTINY, w - 24), Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            } else {
                dc.setColor(fgCol, Graphics.COLOR_TRANSPARENT);
                dc.drawText(cx, (h * 42) / 100, Graphics.FONT_SMALL, truncateToWidth(dc, text, Graphics.FONT_SMALL, w - 24), Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
                dc.setColor(subCol, Graphics.COLOR_TRANSPARENT);
                dc.drawText(cx, (h * 62) / 100, Graphics.FONT_XTINY, truncateToWidth(dc, I18n.getText("WARN_ZERO_SPEED"), Graphics.FONT_XTINY, w - 24), Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            }
            return;
        }

        var boxH = (h * 32) / 100;
        if (boxH < 52) { boxH = 52; }
        var boxY = cy - (boxH / 2);
        var boxW = getSafeWidthAtY(w, h, boxY, boxY + boxH) - 12;
        var boxX = cx - (boxW / 2);

        var isSuccess = _warningIsSuccess || isSuccessNotification(text);
        var bannerBgCol = isSuccess ? COL_GOOD : COL_ALERT;

        dc.setColor(bannerBgCol, bannerBgCol);
        dc.fillRoundedRectangle(boxX, boxY, boxW, boxH, 8);
        dc.setColor(COL_PRIMARY, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(2);
        dc.drawRoundedRectangle(boxX, boxY, boxW, boxH, 8);
        dc.setPenWidth(1);

        if (text.find(" - ") != null) {
            var sepIdx = text.find(" - ");
            var l1 = text.substring(0, sepIdx);
            var l2 = text.substring(sepIdx + 3, text.length());
            dc.setColor(COL_PRIMARY, Graphics.COLOR_TRANSPARENT);
            dc.drawText(cx, boxY + (boxH * 30) / 100, Graphics.FONT_XTINY, truncateToWidth(dc, l1, Graphics.FONT_XTINY, boxW - 12), Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            dc.setColor(COL_ACCENT, Graphics.COLOR_TRANSPARENT);
            dc.drawText(cx, boxY + (boxH * 70) / 100, Graphics.FONT_XTINY, truncateToWidth(dc, l2, Graphics.FONT_XTINY, boxW - 12), Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        } else {
            var mainH = boxH - 8;
            var mainFont = fitFontToBox(dc, text, [Graphics.FONT_SMALL, Graphics.FONT_TINY, Graphics.FONT_XTINY] as Array<Graphics.FontDefinition>, boxW - 12, mainH);
            dc.setColor(COL_PRIMARY, Graphics.COLOR_TRANSPARENT);
            dc.drawText(cx, boxY + (boxH / 2), mainFont, truncateToWidth(dc, text, mainFont, boxW - 12), Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        }
    }
}
