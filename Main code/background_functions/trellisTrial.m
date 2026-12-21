function info = trellisTrial(operAddr, timeoutSec, reuse)
%TRELLISTRIAL Read Trellis's file-save descriptor directly over XIPP/TCP.
%
%   info = trellisTrial()                 the operator from trellisOperator()
%   info = trellisTrial('192.168.42.2')   a specific machine
%   info = trellisTrial(addr, 1.0)        short timeout, for probing
%   info = trellisTrial(addr, 1.0, false)  a throwaway connection, not the
%                                          cached one - for probing hosts that
%                                          may not be Trellis at all
%
%   Returns a struct with fields 'filebase', 'dir' and 'raw'. Throws if the
%   host is not listening, is not Trellis, or answers nothing.
%
%   WHY THIS EXISTS (2026-12-18): xippmex('trial', ...) is broken under TCP.
%   It sends the correct 12-byte request, and Trellis answers correctly with an
%   888-byte property packet, but xippmex never reads that reply -- it waits out
%   a 2.15 s internal timeout and throws "no response". Proven with strace (one
%   sendto to the operator, no matching recv) and by replaying the identical
%   bytes from a plain socket, which DOES get the answer. Trellis is not at
%   fault, and neither is the network: a tcpdump during the failure captured
%   zero further packets.
%
%   The exchange:
%     request (12 bytes)   03 00 00 00 00 00 00 00 96 00 ff 7f
%                          |size=3 (32-bit words)
%                                                   |proc=150 (Trellis file save)
%                                                      |mod=0
%                                                            |prop=32767 (LE)
%     reply  (888 bytes)   de 96 00 00 00 00 00 00 96 00 ff 7f 01 15 ...
%                          |0xde = 222 words = 888 bytes
%     The path sits as a NUL-terminated string about 118 bytes in; this
%     function locates it rather than hardcoding the offset, since the
%     surrounding floats shift.
%
%   See also findTrellis, trellisOperator, xippmexConnect.

if nargin < 1 || isempty(operAddr), operAddr = trellisOperator(); end
if nargin < 2 || isempty(timeoutSec), timeoutSec = 3; end
if nargin < 3 || isempty(reuse), reuse = true; end

PORT   = 2047;
PROC   = 150;     % Trellis's XIPP file-save processor
MODULE = 0;
PROP   = 32767;   % the file-save property

req = uint8([3 0 0 0 0 0 0 0 PROC MODULE 0 0]);
req(11) = uint8(bitand(PROP, 255));
req(12) = uint8(bitshift(PROP, -8));

info = struct('filebase', '', 'dir', '', 'raw', uint8([]));

% Normally the one shared connection (see trellisConn). Probing is the
% exception: findTrellis asks hosts that may not be Trellis, and caching a
% connection to each of those would leave sockets open to machines we have no
% further interest in.
if reuse
    c = trellisConn(operAddr, timeoutSec);
else
    connectTO = max(1, ceil(timeoutSec));
    c = tcpclient(operAddr, PORT, 'Timeout', connectTO, ...
                  'ConnectTimeout', connectTO);
    pause(0.15);
end
write(c, req);

buf = uint8([]);
t0 = tic;
while toc(t0) < timeoutSec
    n = c.NumBytesAvailable;
    if n > 0
        buf = [buf, uint8(read(c, n))]; %#ok<AGROW>
        if numel(buf) >= 888, break; end
    end
    pause(0.05);
end
if ~reuse
    % delete() is what actually releases the descriptor; clearing the variable
    % only works when nothing else holds the handle.
    try, delete(c); catch, end %#ok<NOCOM>
end
info.raw = buf;

if isempty(buf)
    error('trellisTrial:noReply', ...
        'Host %s accepted the connection but sent nothing - not a Trellis operator.', operAddr);
end

% Longest printable run containing a separator.
isPrint = buf >= 32 & buf < 127;
best = ''; cur = '';
for k = 1:numel(buf)
    if isPrint(k)
        cur(end+1) = char(buf(k)); %#ok<AGROW>
    else
        if numel(cur) > numel(best) && (any(cur == '/') || any(cur == '\'))
            best = cur;
        end
        cur = '';
    end
end
if numel(cur) > numel(best) && (any(cur == '/') || any(cur == '\'))
    best = cur;
end

% That run can absorb a stray byte from an adjacent float (a leading 'C' from
% 0x43, for instance), so anchor to a genuine path start: a drive letter or a
% leading slash.
tok = regexp(best, '([A-Za-z]:[\\/].*|/.*)$', 'tokens', 'once');
if ~isempty(tok)
    best = tok{1};
end

info.filebase = best;
info.dir = regexprep(best, '[/\\][^/\\]*$', '');
end
