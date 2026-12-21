function c = trellisConn(operAddr, timeoutSec)
%TRELLISCONN One reused XIPP/TCP connection per Trellis operator.
%
%   c = trellisConn(addr)              a live connection to addr:2047
%   c = trellisConn(addr, timeoutSec)  with a specific timeout
%   trellisConn('close')               close every cached connection
%
%   WHY THIS EXISTS (2026-12-21): trellisRecord used to open a fresh tcpclient
%   on every call and hand it to onCleanup(@() iClose(c)). That closed nothing.
%   The cleanup closure captured c, so the helper's "clear c" dropped only its
%   own argument copy and the socket stayed open for the life of the MATLAB
%   session. MHost2 calls trellisRecord twice a trial (stop, then start), so a
%   run leaked roughly two sockets per trial.
%
%   Measured during a live run: the count climbed linearly from 25 to 283 with
%   14.4 MB of data left unread in kernel buffers, then stalled dead at 283,
%   because MATLAB had used up its 1024 file descriptors (about 741 were
%   already in use before the run). Two separate runs stopped at exactly 283 -
%   the ceiling is MATLAB's, not Trellis's, which is why moving Trellis to
%   another machine changed how many trials it survived but not the outcome.
%
%   Trellis also allocates a Xipp channel per connection, and logged an
%   "XippTcpChannel::InitSock -> It is not possible to connect to a TCP client
%   peer" error for every one: 411 of them in 83 seconds. What reached the user
%   was Trellis reporting "Instrument 1 is offline" once it could accept no
%   more. Reusing one connection fixes the leak, that channel churn and the
%   per-call connect delay together.
%
%   A cached connection is drained before it is handed out, because Trellis
%   volunteers property packets between calls; without that, a reader could
%   pick up a stale descriptor instead of the answer to its own request.
%
%   See also trellisRecord, trellisTrial, findTrellis, trellisOperator.

PORT = 2047;

persistent cache
if isempty(cache)
    cache = struct('addr', {}, 'client', {});
end

% trellisConn('close') - drop everything. Used when a connection has gone
% stale, and by findTrellis after probing, so probes leave nothing behind.
if nargin >= 1 && (ischar(operAddr) || isstring(operAddr)) ...
        && strcmpi(char(operAddr), 'close')
    for k = 1:numel(cache)
        iDrop(cache(k).client);
    end
    cache = struct('addr', {}, 'client', {});
    c = [];
    return
end

if nargin < 1 || isempty(operAddr),   operAddr = trellisOperator(); end
if nargin < 2 || isempty(timeoutSec), timeoutSec = 4; end
operAddr = char(operAddr);

ix = [];
if ~isempty(cache)
    ix = find(strcmp({cache.addr}, operAddr), 1);
end

if ~isempty(ix)
    c = cache(ix).client;
    if iAlive(c)
        iDrain(c);
        return
    end
    iDrop(c);          % Trellis restarted or dropped us; rebuild below
    cache(ix) = [];
end

connectTO = max(1, ceil(timeoutSec));
c = tcpclient(operAddr, PORT, 'Timeout', connectTO, 'ConnectTimeout', connectTO);
pause(0.15);           % Trellis needs a moment after accept before it answers
cache(end+1) = struct('addr', operAddr, 'client', c);
end

% ------------------------------------------------------------------------
function tf = iAlive(c)
tf = false;
try
    if isempty(c) || ~isvalid(c), return, end
    if isprop(c, 'Connected') && ~c.Connected, return, end
    tf = true;
catch
    tf = false;
end
end

function iDrain(c)
% Discard anything Trellis volunteered since the last call.
try
    if c.NumBytesAvailable > 0
        try
            flush(c, 'input');
        catch
            read(c, c.NumBytesAvailable);
        end
    end
catch
    % a dead socket is handled by iAlive on the next pass
end
end

function iDrop(c)
% Close for real. delete() is what releases the file descriptor: clearing a
% variable only helps when nothing else holds the handle, and that assumption
% is exactly what leaked 283 sockets.
try
    if ~isempty(c) && isvalid(c)
        delete(c);
    end
catch
    % already gone
end
end
