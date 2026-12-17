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
%   The operator is reached THROUGH THE NIP, not by connecting to the Trellis
%   PC: addoper('192.168.42.2') is refused, addoper('192.168.42.1') works and
%   xippmex('trial') then returns the real state (status/filebase/incr_num).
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
%   The operator address defaults to the NIP at 192.168.42.1. Override it with
%   an [nip] section in RigConfig.ini:
%       [nip]
%       operator = 192.168.42.1
%
%   See also xippmexRefresh, setupDAQ.

DEFAULT_OPERATOR = '192.168.42.1';   % the NIP; the Trellis PC's own address is refused

% Already connected? Report it and touch nothing. A bare xippmex() is the cheap
% side-effect-free probe; xippmex('time') is NOT -- it reads every stream's
% buffer and has crashed MATLAB (see MHost2's trial-boundary check). Whoever
% opened this connection already added the operator, so do not add it again.
try
    if isequal(xippmex(), 1), status = 1; operOk = true; return, end
catch
    % not connected, or xippmex not loadable yet: fall through and connect
end

% Unconnected: open the connection. Warnings from the failed UDP probe above
% are expected and harmless.
status = 0; operOk = false;
try
    status = double(isequal(xippmex('tcp'), 1));
catch
    status = 0;
end
if ~status, return, end

% Register the Trellis operator so xippmex('trial', ...) works. A failure here
% must not fail the connection: streams, digin and digout are all fine without
% an operator, and a rig running without Trellis recording is a normal state.
oper = DEFAULT_OPERATOR;
try
    ini = rigIni('config');
    if ini.IsSections('nip')
        v = ini.GetValues('nip', 'operator');
        if ~isempty(v), oper = char(string(v)); end
    end
catch
    % no ini, or no [nip] section: keep the default
end
try
    xippmex('addoper', oper, 'wired-only', 5000);
    operOk = true;
catch err
    warning('xippmexConnect:noOperator', ...
        ['Connected to the NIP, but could not add the Trellis operator at %s (%s).\n' ...
         '    Streams, digin and digout work; xippmex(''trial'', ...) will fail with\n' ...
         '    "operator not found", so recording cannot be started from MHost2.\n' ...
         '    Check that Trellis is running, or set [nip] operator= in RigConfig.ini.'], ...
        oper, err.message);
end
end
