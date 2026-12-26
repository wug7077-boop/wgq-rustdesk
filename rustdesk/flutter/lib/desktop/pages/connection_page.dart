// main window right pane

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common/widgets/account_ui_kit.dart';
import 'package:flutter_hbb/common/widgets/connection_page_title.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/desktop/pages/desktop_tab_page.dart';
import 'package:flutter_hbb/desktop/widgets/popup_menu.dart';
import 'package:flutter_hbb/models/account_devices_model.dart';
import 'package:flutter_hbb/models/state_model.dart';
import 'package:get/get.dart';
import 'package:url_launcher/url_launcher_string.dart';
import 'package:window_manager/window_manager.dart';
import 'package:flutter_hbb/models/peer_model.dart';

import '../../common.dart';
import '../../common/formatter/id_formatter.dart';
import '../../common/widgets/autocomplete.dart';
import '../../models/platform_model.dart';
import '../../desktop/widgets/material_mod_popup_menu.dart' as mod_menu;

class OnlineStatusWidget extends StatefulWidget {
  const OnlineStatusWidget({Key? key, this.onSvcStatusChanged})
      : super(key: key);

  final VoidCallback? onSvcStatusChanged;

  @override
  State<OnlineStatusWidget> createState() => _OnlineStatusWidgetState();
}

/// State for the connection page.
class _OnlineStatusWidgetState extends State<OnlineStatusWidget> {
  final _svcStopped = Get.find<RxBool>(tag: 'stop-service');
  final _svcIsUsingPublicServer = true.obs;
  Timer? _updateTimer;

  double get em => 14.0;
  double? get height => bind.isIncomingOnly() ? null : em * 3;

  void onUsePublicServerGuide() {
    const url = "https://rustdesk.com/pricing";
    canLaunchUrlString(url).then((can) {
      if (can) {
        launchUrlString(url);
      }
    });
  }

  @override
  void initState() {
    super.initState();
    _updateTimer = periodic_immediate(Duration(seconds: 1), () async {
      updateStatus();
    });
  }

  @override
  void dispose() {
    _updateTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isIncomingOnly = bind.isIncomingOnly();
    startServiceWidget() => Offstage(
          offstage: !_svcStopped.value,
          child: InkWell(
                  onTap: () async {
                    await start_service(true);
                  },
                  child: Text(translate("Start service"),
                      style: TextStyle(
                          decoration: TextDecoration.underline, fontSize: em)))
              .marginOnly(left: em),
        );

    setupServerWidget() => Flexible(
          child: Offstage(
            offstage: !(!_svcStopped.value &&
                stateGlobal.svcStatus.value == SvcStatus.ready &&
                _svcIsUsingPublicServer.value),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Text(', ', style: TextStyle(fontSize: em)),
                Flexible(
                  child: InkWell(
                    onTap: onUsePublicServerGuide,
                    child: Row(
                      children: [
                        Flexible(
                          child: Text(
                            translate('setup_server_tip'),
                            style: TextStyle(
                                decoration: TextDecoration.underline,
                                fontSize: em),
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              ],
            ),
          ),
        );

    basicWidget() => Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Container(
              height: 8,
              width: 8,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(4),
                color: _svcStopped.value ||
                        stateGlobal.svcStatus.value == SvcStatus.connecting
                    ? kColorWarn
                    : (stateGlobal.svcStatus.value == SvcStatus.ready
                        ? Color.fromARGB(255, 50, 190, 166)
                        : Color.fromARGB(255, 224, 79, 95)),
              ),
            ).marginSymmetric(horizontal: em),
            Container(
              width: isIncomingOnly ? 226 : null,
              child: _buildConnStatusMsg(),
            ),
            // stop
            if (!isIncomingOnly) startServiceWidget(),
            // ready && public
            // No need to show the guide if is custom client.
            if (!isIncomingOnly) setupServerWidget(),
          ],
        );

    return Container(
      height: height,
      child: Obx(() => isIncomingOnly
          ? Column(
              children: [
                basicWidget(),
                Align(
                        child: startServiceWidget(),
                        alignment: Alignment.centerLeft)
                    .marginOnly(top: 2.0, left: 22.0),
              ],
            )
          : basicWidget()),
    ).paddingOnly(right: isIncomingOnly ? 8 : 0);
  }

  _buildConnStatusMsg() {
    widget.onSvcStatusChanged?.call();
    return Text(
      _svcStopped.value
          ? translate("Service is not running")
          : stateGlobal.svcStatus.value == SvcStatus.connecting
              ? translate("connecting_status")
              : stateGlobal.svcStatus.value == SvcStatus.notReady
                  ? translate("not_ready_status")
                  : translate('Ready'),
      style: TextStyle(fontSize: em),
    );
  }

  updateStatus() async {
    final status =
        jsonDecode(await bind.mainGetConnectStatus()) as Map<String, dynamic>;
    final statusNum = status['status_num'] as int;
    if (statusNum == 0) {
      stateGlobal.svcStatus.value = SvcStatus.connecting;
    } else if (statusNum == -1) {
      stateGlobal.svcStatus.value = SvcStatus.notReady;
    } else if (statusNum == 1) {
      stateGlobal.svcStatus.value = SvcStatus.ready;
    } else {
      stateGlobal.svcStatus.value = SvcStatus.notReady;
    }
    _svcIsUsingPublicServer.value = await bind.mainIsUsingPublicServer();
    try {
      stateGlobal.videoConnCount.value = status['video_conn_count'] as int;
    } catch (_) {}
  }
}

/// Connection page for connecting to a remote peer.
class ConnectionPage extends StatefulWidget {
  const ConnectionPage({Key? key}) : super(key: key);

  @override
  State<ConnectionPage> createState() => _ConnectionPageState();
}

/// State for the connection page.
class _ConnectionPageState extends State<ConnectionPage>
    with SingleTickerProviderStateMixin, WindowListener {
  /// Controller for the id input bar.
  final _idController = IDTextEditingController();

  final RxBool _idInputFocused = false.obs;
  final FocusNode _idFocusNode = FocusNode();
  final TextEditingController _idEditingController = TextEditingController();

  String selectedConnectionType = 'Connect';

  bool isWindowMinimized = false;

  final AllPeersLoader _allPeersLoader = AllPeersLoader();

  // https://github.com/flutter/flutter/issues/157244
  Iterable<Peer> _autocompleteOpts = [];

  final _menuOpen = false.obs;

  @override
  void initState() {
    super.initState();
    _allPeersLoader.init(setState);
    _idFocusNode.addListener(onFocusChanged);
    if (_idController.text.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        final lastRemoteId = await bind.mainGetLastRemoteId();
        if (lastRemoteId != _idController.id) {
          setState(() {
            _idController.id = lastRemoteId;
          });
        }
      });
    }
    Get.put<TextEditingController>(_idEditingController);
    Get.put<IDTextEditingController>(_idController);
    windowManager.addListener(this);
  }

  @override
  void dispose() {
    _idController.dispose();
    windowManager.removeListener(this);
    _allPeersLoader.clear();
    _idFocusNode.removeListener(onFocusChanged);
    _idFocusNode.dispose();
    _idEditingController.dispose();
    if (Get.isRegistered<IDTextEditingController>()) {
      Get.delete<IDTextEditingController>();
    }
    if (Get.isRegistered<TextEditingController>()) {
      Get.delete<TextEditingController>();
    }
    super.dispose();
  }

  @override
  void onWindowEvent(String eventName) {
    super.onWindowEvent(eventName);
    if (eventName == 'minimize') {
      isWindowMinimized = true;
    } else if (eventName == 'maximize' || eventName == 'restore') {
      if (isWindowMinimized && isWindows) {
        // windows can't update when minimized.
        Get.forceAppUpdate();
      }
      isWindowMinimized = false;
    }
  }

  @override
  void onWindowEnterFullScreen() {
    // Remove edge border by setting the value to zero.
    stateGlobal.resizeEdgeSize.value = 0;
  }

  @override
  void onWindowLeaveFullScreen() {
    // Restore edge border to default edge size.
    stateGlobal.resizeEdgeSize.value = stateGlobal.isMaximized.isTrue
        ? kMaximizeEdgeSize
        : windowResizeEdgeSize;
  }

  @override
  void onWindowClose() {
    super.onWindowClose();
    bind.mainOnMainWindowClose();
  }

  void onFocusChanged() {
    _idInputFocused.value = _idFocusNode.hasFocus;
    if (_idFocusNode.hasFocus) {
      if (_allPeersLoader.needLoad) {
        _allPeersLoader.getAllPeers();
      }

      final textLength = _idEditingController.value.text.length;
      // Select all to facilitate removing text, just following the behavior of address input of chrome.
      _idEditingController.selection =
          TextSelection(baseOffset: 0, extentOffset: textLength);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isOutgoingOnly = bind.isOutgoingOnly();
    return Column(
      children: [
        const Expanded(child: _AccountConnectionBody()),
        if (!isOutgoingOnly) const Divider(height: 1),
        if (!isOutgoingOnly) OnlineStatusWidget()
      ],
    );
  }

  /// Callback for the connect button.
  /// Connects to the selected peer.
  void onConnect(
      {bool isFileTransfer = false,
      bool isViewCamera = false,
      bool isTerminal = false,
      bool isTcpTunneling = false}) {
    var id = _idController.id;
    connect(context, id,
        isFileTransfer: isFileTransfer,
        isViewCamera: isViewCamera,
        isTerminal: isTerminal,
        isTcpTunneling: isTcpTunneling);
  }

  MenuEntrySubMenu<String> _requestApprovalMenu(BuildContext context) {
    MenuEntryButton<String> action(String title,
            {bool isFileTransfer = false,
            bool isViewCamera = false,
            bool isTerminal = false,
            bool isTcpTunneling = false}) =>
        MenuEntryButton<String>(
          childBuilder: (style) => Text(translate(title), style: style),
          proc: () => connect(context, _idController.id,
              loginMethod: 'request-approval',
              isFileTransfer: isFileTransfer,
              isViewCamera: isViewCamera,
              isTerminal: isTerminal,
              isTcpTunneling: isTcpTunneling),
          padding: EdgeInsets.symmetric(horizontal: kDesktopMenuPadding.left),
          dismissOnClicked: true,
        );

    return MenuEntrySubMenu<String>(
      text: translate('Request approval'),
      dismissParentOnCanceled: true,
      padding: EdgeInsets.symmetric(horizontal: kDesktopMenuPadding.left),
      arrowScale: MenuConfig.iconScale,
      entries: [
        action('Connect'),
        action('Transfer file', isFileTransfer: true),
        if (!isViewCameraMenuHidden()) action('View camera', isViewCamera: true),
        if (!isTerminalMenuHidden())
          action('${translate('Terminal')} (beta)', isTerminal: true),
        if (isDesktop && !isTcpTunnelingMenuHidden())
          action('TCP tunneling', isTcpTunneling: true),
      ],
    );
  }

  /// UI for the remote ID TextField.
  /// Search for a peer.
  Widget _buildRemoteIDTextField(BuildContext context) {
    var w = Container(
      width: 320 + 20 * 2,
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 22),
      decoration: BoxDecoration(
          borderRadius: const BorderRadius.all(Radius.circular(13)),
          border: Border.all(color: Theme.of(context).colorScheme.background)),
      child: Ink(
        child: Column(
          children: [
            getConnectionPageTitle(context, false).marginOnly(bottom: 15),
            Row(
              children: [
                Expanded(
                    child: RawAutocomplete<Peer>(
                  optionsBuilder: (TextEditingValue textEditingValue) {
                    if (textEditingValue.text == '') {
                      _autocompleteOpts = const Iterable<Peer>.empty();
                    } else if (_allPeersLoader.peers.isEmpty &&
                        !_allPeersLoader.isPeersLoaded) {
                      Peer emptyPeer = Peer(
                        id: '',
                        username: '',
                        hostname: '',
                        alias: '',
                        platform: '',
                        tags: [],
                        hash: '',
                        password: '',
                        forceAlwaysRelay: false,
                        rdpPort: '',
                        rdpUsername: '',
                        loginName: '',
                        device_group_name: '',
                        note: '',
                      );
                      _autocompleteOpts = [emptyPeer];
                    } else {
                      String textWithoutSpaces =
                          textEditingValue.text.replaceAll(" ", "");
                      if (int.tryParse(textWithoutSpaces) != null) {
                        textEditingValue = TextEditingValue(
                          text: textWithoutSpaces,
                          selection: textEditingValue.selection,
                        );
                      }
                      String textToFind = textEditingValue.text.toLowerCase();
                      _autocompleteOpts = _allPeersLoader.peers
                          .where((peer) =>
                              peer.id.toLowerCase().contains(textToFind) ||
                              peer.username
                                  .toLowerCase()
                                  .contains(textToFind) ||
                              peer.hostname
                                  .toLowerCase()
                                  .contains(textToFind) ||
                              peer.alias.toLowerCase().contains(textToFind))
                          .toList();
                      _allPeersLoader.queryOnlines(_autocompleteOpts);
                    }
                    return _autocompleteOpts;
                  },
                  focusNode: _idFocusNode,
                  textEditingController: _idEditingController,
                  fieldViewBuilder: (
                    BuildContext context,
                    TextEditingController fieldTextEditingController,
                    FocusNode fieldFocusNode,
                    VoidCallback onFieldSubmitted,
                  ) {
                    updateTextAndPreserveSelection(
                        fieldTextEditingController, _idController.text);
                    return Obx(() => TextField(
                          autocorrect: false,
                          enableSuggestions: false,
                          keyboardType: TextInputType.visiblePassword,
                          focusNode: fieldFocusNode,
                          style: const TextStyle(
                            fontFamily: 'WorkSans',
                            fontSize: 22,
                            height: 1.4,
                          ),
                          maxLines: 1,
                          cursorColor:
                              Theme.of(context).textTheme.titleLarge?.color,
                          decoration: InputDecoration(
                              filled: false,
                              counterText: '',
                              hintText: _idInputFocused.value
                                  ? null
                                  : translate('Enter Remote ID'),
                              contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 15, vertical: 13)),
                          controller: fieldTextEditingController,
                          inputFormatters: [IDTextInputFormatter()],
                          onChanged: (v) {
                            _idController.id = v;
                          },
                          onSubmitted: (_) {
                            onConnect();
                          },
                        ).workaroundFreezeLinuxMint());
                  },
                  onSelected: (option) {
                    setState(() {
                      _idController.id = option.id;
                      FocusScope.of(context).unfocus();
                    });
                  },
                  optionsViewBuilder: (BuildContext context,
                      AutocompleteOnSelected<Peer> onSelected,
                      Iterable<Peer> options) {
                    options = _autocompleteOpts;
                    double maxHeight = options.length * 50;
                    if (options.length == 1) {
                      maxHeight = 52;
                    } else if (options.length == 3) {
                      maxHeight = 146;
                    } else if (options.length == 4) {
                      maxHeight = 193;
                    }
                    maxHeight = maxHeight.clamp(0, 200);

                    return Align(
                      alignment: Alignment.topLeft,
                      child: Container(
                          decoration: BoxDecoration(
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withOpacity(0.3),
                                blurRadius: 5,
                                spreadRadius: 1,
                              ),
                            ],
                          ),
                          child: ClipRRect(
                              borderRadius: BorderRadius.circular(5),
                              child: Material(
                                elevation: 4,
                                child: ConstrainedBox(
                                  constraints: BoxConstraints(
                                    maxHeight: maxHeight,
                                    maxWidth: 319,
                                  ),
                                  child: _allPeersLoader.peers.isEmpty &&
                                          !_allPeersLoader.isPeersLoaded
                                      ? Container(
                                          height: 80,
                                          child: Center(
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                            ),
                                          ))
                                      : Padding(
                                          padding:
                                              const EdgeInsets.only(top: 5),
                                          child: ListView(
                                            children: options
                                                .map((peer) =>
                                                    AutocompletePeerTile(
                                                        onSelect: () =>
                                                            onSelected(peer),
                                                        peer: peer))
                                                .toList(),
                                          ),
                                        ),
                                ),
                              ))),
                    );
                  },
                )),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(top: 13.0),
              child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                SizedBox(
                  height: 28.0,
                  child: ElevatedButton(
                    onPressed: () {
                      onConnect();
                    },
                    child: Text(translate("Connect")),
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  height: 28.0,
                  width: 28.0,
                  decoration: BoxDecoration(
                    border: Border.all(color: Theme.of(context).dividerColor),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Center(
                    child: StatefulBuilder(
                      builder: (context, setState) {
                        var offset = Offset(0, 0);
                        return Obx(() => InkWell(
                              child: _menuOpen.value
                                  ? Transform.rotate(
                                      angle: pi,
                                      child: Icon(IconFont.more, size: 14),
                                    )
                                  : Icon(IconFont.more, size: 14),
                              onTapDown: (e) {
                                offset = e.globalPosition;
                              },
                              onTap: () async {
                                _menuOpen.value = true;
                                final x = offset.dx;
                                final y = offset.dy;
                                await mod_menu
                                    .showMenu(
                                  context: context,
                                  position: RelativeRect.fromLTRB(x, y, x, y),
                                  items: [
                                    (
                                      'Transfer file',
                                      () => onConnect(isFileTransfer: true)
                                    ),
                                    if (!isViewCameraMenuHidden())
                                      (
                                        'View camera',
                                        () => onConnect(isViewCamera: true)
                                      ),
                                    if (!isTerminalMenuHidden())
                                      (
                                        '${translate('Terminal')} (beta)',
                                        () => onConnect(isTerminal: true)
                                      ),
                                    // `connect` routes this through the
                                    // desktop path only; the peer card gates
                                    // it the same way.
                                    if (isDesktop && !isTcpTunnelingMenuHidden())
                                      (
                                        'TCP tunneling',
                                        () => onConnect(isTcpTunneling: true)
                                      ),
                                  ]
                                      .map<MenuEntryBase<String>>(
                                          (e) => MenuEntryButton<String>(
                                            childBuilder: (TextStyle? style) =>
                                                Text(
                                              translate(e.$1),
                                              style: style,
                                            ),
                                            proc: () => e.$2(),
                                            padding: EdgeInsets.symmetric(
                                                horizontal:
                                                    kDesktopMenuPadding.left),
                                            dismissOnClicked: true,
                                          ))
                                      .followedBy([
                                        MenuEntryDivider<String>(),
                                        _requestApprovalMenu(context),
                                      ])
                                      .map((e) => e.build(
                                          context,
                                          const MenuConfig(
                                              commonColor: CustomPopupMenuTheme
                                                  .commonColor,
                                              height:
                                                  CustomPopupMenuTheme.height,
                                              dividerHeight:
                                                  CustomPopupMenuTheme
                                                      .dividerHeight)))
                                      .expand((i) => i)
                                      .toList(),
                                  elevation: 8,
                                )
                                    .then((_) {
                                  _menuOpen.value = false;
                                });
                              },
                            ));
                      },
                    ),
                  ),
                ),
              ]),
            ),
          ],
        ),
      ),
    );
    return Container(
        constraints: const BoxConstraints(maxWidth: 600), child: w);
  }
}

class _AccountConnectionBody extends StatefulWidget {
  const _AccountConnectionBody({Key? key}) : super(key: key);

  @override
  State<_AccountConnectionBody> createState() => _AccountConnectionBodyState();
}

class _AccountConnectionBodyState extends State<_AccountConnectionBody> {
  final _serverCtrl = TextEditingController();
  final _userCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  final _searchCtrl = TextEditingController();
  bool _loggingIn = false;
  bool _obscurePass = true;
  String? _loginError;
  String _statusFilter = 'all';
  Worker? _prefillServerWorker;
  Worker? _prefillUserWorker;

  @override
  void initState() {
    super.initState();
    _initDefaults();
    _prefillServerWorker = ever<String>(gFFI.userModel.prefillServer, (v) {
      if (v.isNotEmpty && mounted) {
        _serverCtrl.text = v;
      }
    });
    _prefillUserWorker = ever<String>(gFFI.userModel.prefillUsername, (v) {
      if (v.isNotEmpty && mounted) {
        _userCtrl.text = v;
      }
    });
    if (gFFI.userModel.isLogin) {
      gFFI.accountDevicesModel.startPolling();
    }
  }

  Future<void> _initDefaults() async {
    if (gFFI.userModel.prefillServer.value.isNotEmpty) {
      _serverCtrl.text = gFFI.userModel.prefillServer.value;
    } else {
      final savedApi = (await bind.mainGetApiServer()).trim();
      final isPublic = await bind.mainIsUsingPublicServer();
      if (savedApi.isNotEmpty &&
          !isPublic &&
          !savedApi.toLowerCase().contains('rustdesk.com') &&
          _serverCtrl.text.isEmpty &&
          mounted) {
        _serverCtrl.text = savedApi;
      }
    }
    if (gFFI.userModel.prefillUsername.value.isNotEmpty) {
      _userCtrl.text = gFFI.userModel.prefillUsername.value;
    } else {
      final savedUser = bind.mainGetLocalOption(key: 'account_user').trim();
      if (savedUser.isNotEmpty && _userCtrl.text.isEmpty && mounted) {
        _userCtrl.text = savedUser;
      }
    }
  }

  @override
  void dispose() {
    _prefillServerWorker?.dispose();
    _prefillUserWorker?.dispose();
    _serverCtrl.dispose();
    _userCtrl.dispose();
    _passCtrl.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _doLogin() async {
    if (_loggingIn) return;
    setState(() {
      _loggingIn = true;
      _loginError = null;
    });
    final err = await gFFI.userModel.loginWithServer(
      serverInput: _serverCtrl.text,
      username: _userCtrl.text,
      password: _passCtrl.text,
    );
    if (!mounted) return;
    setState(() {
      _loggingIn = false;
      _loginError = err;
      if (err == null) {
        _passCtrl.clear();
      }
    });
  }

  Widget _buildLoginView(BuildContext context) {
    final p = AccountPalette.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: AccountSurfaceCard(
            padding: const EdgeInsets.all(26),
            radius: 16,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    AccountIconBadge(
                      icon: Icons.hub_outlined,
                      bgColor: p.primarySoft,
                      fgColor: p.primaryText,
                      size: 40,
                      iconSize: 21,
                      radius: 11,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '账号登录',
                            style: TextStyle(
                              fontSize: 19,
                              fontWeight: FontWeight.w700,
                              color: p.text,
                            ),
                          ),
                          Text(
                            '同账号设备免密互联 · 跨账号访问隔离',
                            style: TextStyle(fontSize: 12, color: p.muted),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                const AccountFieldLabel('服务端地址'),
                TextField(
                  controller: _serverCtrl,
                  style: TextStyle(color: p.text, fontSize: 13.5),
                  decoration: accountInputDecoration(
                    p,
                    hintText: 'IP 或域名，默认端口 21114',
                    prefixIcon:
                        Icon(Icons.dns_outlined, size: 18, color: p.muted),
                  ),
                ),
                const SizedBox(height: 12),
                const AccountFieldLabel('用户名'),
                TextField(
                  controller: _userCtrl,
                  style: TextStyle(color: p.text, fontSize: 13.5),
                  decoration: accountInputDecoration(
                    p,
                    hintText: '请输入账号用户名',
                    prefixIcon:
                        Icon(Icons.person_outline, size: 18, color: p.muted),
                  ),
                ),
                const SizedBox(height: 12),
                const AccountFieldLabel('密码'),
                TextField(
                  controller: _passCtrl,
                  obscureText: _obscurePass,
                  onSubmitted: (_) => _doLogin(),
                  style: TextStyle(color: p.text, fontSize: 13.5),
                  decoration: accountInputDecoration(
                    p,
                    hintText: '请输入账号密码',
                    prefixIcon:
                        Icon(Icons.lock_outline, size: 18, color: p.muted),
                    suffixIcon: IconButton(
                      icon: Icon(
                        _obscurePass
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                        size: 18,
                        color: p.muted,
                      ),
                      onPressed: () =>
                          setState(() => _obscurePass = !_obscurePass),
                    ),
                  ),
                ),
                if (_loginError != null) ...[
                  const SizedBox(height: 12),
                  AccountBanner.danger(p, _loginError!),
                ],
                const SizedBox(height: 18),
                ElevatedButton.icon(
                  style: accountPrimaryBtnStyle(p, height: 42),
                  onPressed: _loggingIn ? null : _doLogin,
                  icon: _loggingIn
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.login, size: 18),
                  label: Text(_loggingIn ? '正在登录...' : '登录账号'),
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  style: accountOutlineBtnStyle(p, height: 40),
                  onPressed: () {
                    DesktopTabPage.onAddSshDeploy(
                      onQuickLoginFill: (server, username) {
                        if (!mounted) return;
                        _serverCtrl.text = server;
                        _userCtrl.text = username;
                      },
                    );
                  },
                  icon: const Icon(Icons.cloud_upload_outlined, size: 17),
                  label: const Text('通过 SSH 部署或注册服务端'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _confirmUnbind(AccountDevice device) async {
    final p = AccountPalette.of(context);
    final ok = await showWbResponsiveModal<bool>(
      context: context,
      title: '解绑设备',
      subtitle: device.displayTitle,
      bodyBuilder: (ctx) => Text(
        '确定从当前账号解绑设备 "${device.displayTitle}" (${formatGroupedDeviceId(device.deviceId)}) 吗？解绑后将无法再免密直连该设备。',
        style: TextStyle(color: AccountPalette.of(ctx).muted, fontSize: 13),
      ),
      actionsBuilder: (ctx) => [
        OutlinedButton(
          style: accountOutlineBtnStyle(p),
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('取消'),
        ),
        TextButton(
          style: accountDangerSoftBtnStyle(p),
          onPressed: () => Navigator.of(ctx).pop(true),
          child: const Text('确定解绑'),
        ),
      ],
    );
    if (ok != true) return;
    final err = await gFFI.accountDevicesModel.unbindDevice(device.deviceId);
    if (!mounted) return;
    if (err != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('解绑失败: $err'), backgroundColor: Colors.red),
      );
    }
  }

  Widget _buildDevicesView(BuildContext context) {
    final p = AccountPalette.of(context);
    final devicesModel = gFFI.accountDevicesModel;
    final username = gFFI.userModel.userName.value;
    final isAdmin = gFFI.userModel.isAdmin.value;
    final serverAddr = gFFI.userModel.serverAddress.value;
    final allDevices = devicesModel.devices;
    final onlineCount = allDevices.where((d) => d.online).length;
    final offlineCount = allDevices.length - onlineCount;
    final loading = devicesModel.loading.value;
    final err = devicesModel.error.value;
    final bypassTunEnabled = mainGetLocalBoolOptionSync(kOptionEnableBypassTun);
    final query = _searchCtrl.text.trim().toLowerCase();
    final devices = allDevices.where((d) {
      if (_statusFilter == 'online' && !d.online) return false;
      if (_statusFilter == 'offline' && d.online) return false;
      if (query.isEmpty) return true;
      return d.displayTitle.toLowerCase().contains(query) ||
          d.deviceId.toLowerCase().contains(query) ||
          d.os.toLowerCase().contains(query) ||
          cleanDisplayIp(d.lastIp).toLowerCase().contains(query);
    }).toList();

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Workbench 4-Card Operational Overview Hero Strip
          WbHeroGrid(
            desktopColumns: 4,
            mobileColumns: 2,
            breakpoint: 680,
            children: [
              WbHeroCard(
                label: '在线设备',
                topTrailing: WbStatusDot(
                  color: onlineCount > 0 ? p.ok : p.subtle,
                  pulse: onlineCount > 0,
                ),
                value: Text(
                  '$onlineCount / ${allDevices.length}',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    fontFamily: 'monospace',
                    color: onlineCount > 0 ? p.okText : p.text,
                  ),
                ),
                sub: onlineCount > 0 ? '同账号设备可免密直连' : '暂无其他在线设备',
              ),
              WbHeroCard(
                label: '当前账号',
                topTrailing: isAdmin
                    ? AccountPill.amber(p, '管理员')
                    : AccountPill.blue(p, '用户'),
                value: Text(
                  username.isEmpty ? '-' : username,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    color: p.text,
                  ),
                ),
                sub: '跨账号与陌生 ID 已隔离',
              ),
              WbHeroCard(
                label: '托管服务端',
                topTrailing: WbStatusDot(color: p.primary),
                value: Text(
                  serverAddr.isEmpty ? '同步中' : compactServerHost(serverAddr),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    fontFamily: 'monospace',
                    color: p.text,
                  ),
                ),
                sub: '零 Key 自动托管会话',
              ),
              WbHeroCard(
                label: '绕过 TUN 通道',
                topTrailing: WbStatusDot(
                  color: bypassTunEnabled ? p.ok : p.subtle,
                ),
                value: Text(
                  bypassTunEnabled ? '已开启' : '未开启',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: bypassTunEnabled ? p.okText : p.muted,
                  ),
                ),
                sub: '防代理/VPN 劫持直连打洞',
              ),
            ],
          ),
          const SizedBox(height: 14),
          // Workbench Toolbar: title + filter pills + search + refresh
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: [
              Wrap(
                spacing: 6,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    '我的账号设备',
                    style: TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w700,
                      color: p.text,
                    ),
                  ),
                  const SizedBox(width: 4),
                  WbFilterPill(
                    label: '全部 (${allDevices.length})',
                    active: _statusFilter == 'all',
                    onTap: () => setState(() => _statusFilter = 'all'),
                  ),
                  WbFilterPill(
                    label: '在线 ($onlineCount)',
                    active: _statusFilter == 'online',
                    onTap: () => setState(() => _statusFilter = 'online'),
                  ),
                  WbFilterPill(
                    label: '离线 ($offlineCount)',
                    active: _statusFilter == 'offline',
                    onTap: () => setState(() => _statusFilter = 'offline'),
                  ),
                ],
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 220,
                    child: TextField(
                      controller: _searchCtrl,
                      onChanged: (_) => setState(() {}),
                      style: TextStyle(color: p.text, fontSize: 12.5),
                      decoration: accountInputDecoration(
                        p,
                        hintText: '搜索主机名 / ID / IP',
                        prefixIcon:
                            Icon(Icons.search, size: 16, color: p.muted),
                        suffixIcon: query.isEmpty
                            ? null
                            : IconButton(
                                icon: Icon(Icons.close,
                                    size: 15, color: p.muted),
                                onPressed: () {
                                  _searchCtrl.clear();
                                  setState(() {});
                                },
                              ),
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 7),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    style: accountOutlineBtnStyle(p, height: 34),
                    onPressed: loading ? null : () => devicesModel.refresh(),
                    icon: const Icon(Icons.refresh, size: 15),
                    label: const Text('刷新'),
                  ),
                ],
              ),
            ],
          ),
          if (err.isNotEmpty) ...[
            const SizedBox(height: 10),
            AccountBanner.danger(p, err),
          ],
          const SizedBox(height: 12),
          Expanded(
            child: devices.isEmpty
                ? Center(
                    child: loading
                        ? const CircularProgressIndicator()
                        : Text(
                            query.isEmpty && _statusFilter == 'all'
                                ? '当前账号下暂无已绑定设备'
                                : '当前筛选条件下暂无设备',
                            style: TextStyle(color: p.muted, fontSize: 13),
                          ),
                  )
                : ListView.separated(
                    itemCount: devices.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (ctx, idx) {
                      final d = devices[idx];
                      return AccountSurfaceCard(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 11),
                        radius: AccountPalette.radiusMd,
                        child: Row(
                          children: [
                            Stack(
                              clipBehavior: Clip.none,
                              children: [
                                AccountIconBadge(
                                  icon: osIconFor(d.os),
                                  bgColor:
                                      d.online ? p.primarySoft : p.surface2,
                                  fgColor: d.online ? p.primaryText : p.muted,
                                  borderColor: d.online
                                      ? p.primary.withOpacity(0.18)
                                      : p.border,
                                  size: 36,
                                  iconSize: 18,
                                  radius: AccountPalette.radiusSm,
                                ),
                                Positioned(
                                  right: -2,
                                  bottom: -2,
                                  child: Container(
                                    padding: const EdgeInsets.all(1.5),
                                    decoration: BoxDecoration(
                                      color: p.card,
                                      shape: BoxShape.circle,
                                    ),
                                    child: WbStatusDot(
                                      color: d.online ? p.ok : p.subtle,
                                      size: 7.5,
                                      pulse: d.online,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Flexible(
                                        child: Text(
                                          d.displayTitle,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 14,
                                            fontWeight: FontWeight.w600,
                                            color: p.text,
                                          ),
                                        ),
                                      ),
                                      if (d.isSelf) ...[
                                        const SizedBox(width: 8),
                                        AccountPill.blue(p, '本机'),
                                      ],
                                    ],
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    singleLineDeviceMeta(
                                      deviceId: d.deviceId,
                                      os: d.os,
                                      ip: d.lastIp,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontFamily: 'monospace',
                                      color: p.muted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 10),
                            if (!d.isSelf) ...[
                              ElevatedButton.icon(
                                style: accountPrimaryBtnStyle(p, height: 32),
                                onPressed: () => connect(context, d.deviceId),
                                icon:
                                    const Icon(Icons.desktop_windows, size: 14),
                                label: const Text('连接桌面'),
                              ),
                              const SizedBox(width: 6),
                              OutlinedButton.icon(
                                style: accountOutlineBtnStyle(p, height: 32),
                                onPressed: () => connect(context, d.deviceId,
                                    isFileTransfer: true),
                                icon: const Icon(Icons.folder_open, size: 14),
                                label: const Text('文件'),
                              ),
                              const SizedBox(width: 6),
                              OutlinedButton.icon(
                                style: accountOutlineBtnStyle(p, height: 32),
                                onPressed: () => connect(context, d.deviceId,
                                    isTerminal: true),
                                icon: const Icon(Icons.terminal, size: 14),
                                label: const Text('终端'),
                              ),
                              const SizedBox(width: 4),
                            ],
                            PopupMenuButton<String>(
                              icon: Icon(Icons.more_vert,
                                  size: 18, color: p.muted),
                              color: p.card,
                              onSelected: (val) {
                                if (val == 'unbind') _confirmUnbind(d);
                              },
                              itemBuilder: (_) => [
                                PopupMenuItem<String>(
                                  value: 'unbind',
                                  child: Row(
                                    children: [
                                      Icon(Icons.link_off,
                                          size: 16, color: p.danger),
                                      const SizedBox(width: 8),
                                      Text('解绑设备',
                                          style: TextStyle(
                                              color: p.danger, fontSize: 13)),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      if (!gFFI.userModel.isLogin) {
        return _buildLoginView(context);
      }
      return _buildDevicesView(context);
    });
  }
}
