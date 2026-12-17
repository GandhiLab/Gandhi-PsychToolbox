function status = xippmexConnect()
%XIPPMEXCONNECT Ensure this process has a xippmex connection to the NIP (TCP).
%   status = xippmexConnect  returns 1 when this process is connected to the
%   NIP and 0 when it could not connect. Safe to call at any time: a process
%   that is already connected has that reported back without its connection
%   being touched, and only an unconnected process actually opens one.
%
%   Why TCP: the NIP no longer answers xippmex's UDP discovery. Measured on
%   rig2 on 2026-12-17, against the xippmex already on the path (1.7.2.97,
%   Jun 2022), with Trellis up on 192.168.42.2:
%       xippmex()       -> false, warning "unable to connect to processor"
%       xippmex('tcp')  -> true,  NIP clock and all 30 analog electrodes read
%   So this needs no newer xippmex: 1.7.2.97 already accepts the option. The
%   Trellis TCP listener is on 192.168.42.2 ports 15100-15101.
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
%   Every other call ('cont', 'digin', 'digout', 'trial', 'elec', 'spike',
%   'time', 'close') is transport-agnostic and unchanged.
%
%   The compiled RewardHandler cannot call this: it is built from its own
%   RewardHandler.prj, which bundles only RewardHandler.m, getsecs.m,
%   IniConfig.m and /opt/Trellis/Tools/xippmex. It calls xippmex('tcp') inline
%   instead -- keep the two in step, and remember that changing it means a
%   rebuild and a sudo install (see RewardHandler/.../install_rewardhandler.sh).
%
%   See also xippmexRefresh, setupDAQ.

% Already connected? Report it and touch nothing. A bare xippmex() is the cheap
% side-effect-free probe; xippmex('time') is NOT -- it reads every stream's
% buffer and has crashed MATLAB (see MHost2's trial-boundary check).
try
    if isequal(xippmex(), 1), status = 1; return, end
catch
    % not connected, or xippmex not loadable yet: fall through and connect
end

% Unconnected: open the connection. Warnings from the failed UDP probe above
% are expected and harmless.
try
    status = double(isequal(xippmex('tcp'), 1));
catch
    status = 0;
end
end
