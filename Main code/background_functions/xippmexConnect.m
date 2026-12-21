function [status, operOk] = xippmexConnect()
%XIPPMEXCONNECT Ensure this process has a xippmex connection to the NIP (TCP).
%   status = xippmexConnect  returns 1 when this process is connected to the
%   NIP and 0 when it could not connect. Safe to call at any time: a process
%   that is already connected has that reported back without its connection
%   being touched, and only an unconnected process actually opens one.
%
%   [status, operOk] = xippmexConnect  also reports whether the Trellis
%   operator was registered. status is about the data path (streams, digin,
%   digout); operOk is about file saving (xippmex('trial', ...)). They fail
%   independently, so a connected system with operOk false still streams and
%   still gives reward, it just cannot start or query a recording.
%
%   Why TCP: the NIP no longer answers xippmex's UDP discovery. Measured on
%   rig2 on 2026-12-17, against the xippmex already on the path (1.7.2.97,
%   Jun 2022), with Trellis up on 192.168.42.2:
%       xippmex()       -> false, warning "unable to connect to processor"
%       xippmex('tcp')  -> true,  NIP clock and all 30 analog electrodes read
%   So this needs no newer xippmex: 1.7.2.97 already accepts the option. The
%   Trellis TCP listener is on 192.168.42.2 ports 15100-15101.
%
%   Why addoper: UDP discovery also found the Trellis OPERATOR, which is what
%   serves xippmex('trial', ...). Over TCP nothing is broadcast, so without an
%   explicit addoper every trial call fails with "operator not found" -- which
%   is what broke MHost2's Start button at MHost2/ButtonPushed line 2400.
%   MEASURED 2026-12-18, and it is counter-intuitive: the operator that
%   answers xippmex('trial', ...) is the **NIP at 192.168.42.1**, NOT the
%   Trellis PC. Both register and return a handle, but only the NIP replies:
%
%       addoper('192.168.42.1') -> 19572928 ; trial [0.15 s] OK
%       addoper('192.168.42.2') -> 36350144 ; trial [2.15 s] "no response"
%
%   Adding Trellis as the operator is actively harmful: every trial call then
%   blocks for a 2.15 s internal timeout and throws, which freezes MHost2's UI
%   and leaves TrellisDir unassigned. Packet capture (tcpdump, 40 s, trial
%   called ~8x) showed xippmex transmits NOTHING in that case - no TCP on
%   2047, no UDP, no broadcast - so the timeout is internal, not a network
%   fault. Trellis does listen on 2047 and the socket does establish; it just
%   never serves trial.
%
%   Known limitation: trial.filebase comes back as a bare name such as
%   "datafile" with no directory, so MHost2's circle-arrow "Trellis dir"
%   button cannot recover a path from it - regexprep has no separator to
%   strip. The trial descriptor carries only filebase/auto_incr/stop_time/
%   incr_num/error_msg; there is no directory field in the protocol.
%
%   IMPORTANT -- 'tcp' is a STARTUP OPTION, not a command, and it is accepted
%   only while this process is unconnected. Calling xippmex('tcp') on an
%   ALREADY connected process ERRORS with
%       xippmex command string 'tcp' not recognized
%   because the startup-option parser is skipped once a connection exists and
%   'tcp' falls through to the command table. That is why this function probes
%   before it connects, rather than just calling xippmex('tcp') and catching.
%
%   A bare xippmex() is now a QUERY ONLY. While connected it still returns true
%   and disturbs nothing, which is what MHost2's between-trial health check
%   wants; but on an unconnected process it can no longer open a connection,
%   because it tries UDP and fails. Connect through this function instead.
%
%   Every other call ('cont', 'digin', 'digout', 'elec', 'spike', 'time',
%   'close') is transport-agnostic and unchanged.
%
%   The compiled RewardHandler cannot call this: it is built from its own
%   RewardHandler.prj, which bundles only RewardHandler.m, getsecs.m,
%   IniConfig.m and /opt/Trellis/Tools/xippmex. It calls xippmex('tcp') inline
%   instead -- keep the two in step. It needs no operator: it only uses
%   'digin' and 'digout', which are served by the NIP itself.
%
%   The operator address defaults to the NIP at 192.168.42.1. Override it
%   with an [nip] section in RigConfig.ini:
%       [nip]
%       operator = 192.168.42.1
%
%   To check an operator is really serving trial, time it: a working operator
%   answers in ~0.15 s. Anything near 2.15 s means the internal timeout and a
%   dead operator, however healthy addoper and the TCP socket look.
%
%   See also xippmexRefresh, setupDAQ.

DEFAULT_OPERATOR = '192.168.42.6';   % TRELLIS. Trellis owns trials, file paths
                                     % and start/stop - the operator must be the
                                     % machine running Trellis (now rig2 itself;
                                     % it was 192.168.42.2 when Trellis ran on the
                                     % Windows box).
                                     %
                                     % NEVER point this at the NIP (192.168.42.1).
                                     % The NIP accepts addoper and answers trial in
                                     % 0.15 s from its OWN persistent descriptor,
                                     % which Trellis never sees. MEASURED 2026-12-18:
                                     % the File Name was changed to tcptest123 in
                                     % Trellis and the NIP still returned "datafile".
                                     % That is a silent wrong answer - far worse than
                                     % an error - and MHost2 would record against a
                                     % path Trellis knows nothing about.
                                     %
                                     % Override per rig with [nip] operator= in
                                     % RigConfig.ini.
status = 0; operOk = false;

% Which operator we have already registered on the CURRENT xippmex link.
% setupDAQ calls this function once per trial, and addoper opens a connection
% to the operator, so re-registering every trial is both pointless and a
% candidate for the socket growth seen on 2026-12-21 (see trellisConn).
% Registering once per link is the correct behaviour either way.
persistent registeredOper
if isempty(registeredOper), registeredOper = ''; end

% Reuse a live connection. 'tcp' is a STARTUP option and ERRORS once connected,
% so never call it on a live link. NOTE 2026-12-18: the old code returned
% operOk = true here without adding an operator at all, so a warm relaunch
% reported a healthy operator it had never registered.
connected = false;
try, connected = isequal(xippmex(), 1); catch, end
if connected
    status = 1;
else
    registeredOper = '';          % a fresh link has no operator registered yet
    try
        status = double(isequal(xippmex('tcp'), 1));
    catch
        status = 0;
    end
end
if ~status, registeredOper = ''; return, end

% One resolver for the whole app, so startup discovery (findTrellis) and the
% Trellis-dir button cannot disagree about which Trellis we are controlling.
oper = DEFAULT_OPERATOR;
try
    oper = trellisOperator();
catch
end

if ~strcmp(registeredOper, oper)
    try
        xippmex('addoper', oper, 'wired-only', 5000);
        registeredOper = oper;
    catch err
        registeredOper = '';
        warning('xippmexConnect:noOperator', ...
            ['Connected to the NIP, but the operator at %s was refused (%s).\n' ...
             '    Streams, digin and digout work; xippmex(''trial'', ...) will fail,\n' ...
             '    so recording cannot be started or queried from MHost2.\n' ...
             '    Set [nip] operator= in RigConfig.ini.'], oper, err.message);
        return
    end
end

% addoper succeeding proves only that something answered on port 2047, so
% verify by actually reading Trellis's file-save descriptor.
%
% This deliberately uses trellisTrial, NOT xippmex('trial'). xippmex('trial')
% is broken under TCP - it sends the right request and never reads the reply,
% so it ALWAYS fails here (2.15 s wasted per launch, and a false negative even
% when Trellis is perfectly healthy). trellisTrial speaks XIPP directly and
% answers in ~0.3 s. See trellisTrial.m for the wire format and the evidence.
try
    trellisTrial(oper, 2);
    operOk = true;
catch err
    operOk = false;
    warning('xippmexConnect:operatorSilent', ...
        ['The operator at %s accepted the connection but did not return a\n' ...
         '    file-save descriptor (%s). Recording cannot be controlled from\n' ...
         '    MHost2. Streams, digin and digout are unaffected.'], oper, err.message);
end
end
