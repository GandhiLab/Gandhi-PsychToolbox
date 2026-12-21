function info = trellisRecord(action, filebase, operAddr, timeoutSec)
%TRELLISRECORD Start or stop Trellis recording directly over XIPP/TCP.
%
%   trellisRecord('start')            start recording now
%   trellisRecord('start', filebase)  set the file base, then start
%   trellisRecord('stop')             stop recording
%   info = trellisRecord('status')    read the state without changing it
%
%   info has fields 'status' ('stopped'|'starting'|'recording'|'unknown'),
%   'code', 'filebase', 'dir' and 'number' (the file number this recording is
%   using). 'incr_num' is a second name for 'number': that is what the field was
%   called in the struct xippmex('trial') used to return, and MHost2 reads it
%   under that name (Run_Experiment, where it becomes trial.trellis_trial_number).
%   Measured, not assumed: 'number' holds steady across start, recording and stop
%   and matches the file that is actually written - number=14 produced
%   numtest0014.nev - so it names the current file, not the one after it.
%
%   WHY THIS EXISTS (2026-12-19): xippmex('trial','recording',...) cannot work
%   under TCP. strace shows it sends ONLY the 12-byte read request, waits for a
%   reply it never reads, and aborts BEFORE sending any write - so the start
%   command never reaches Trellis at all. It is not refused, it is never issued.
%
%   HOW IT WORKS: read the 888-byte trial descriptor (proc 150, property
%   32767), change three fields, and write all 888 bytes back on the same
%   connection. Trellis's TrellisFileSaveCache::HandleCfg applies it. Three
%   things each had to be right, and each one silently did nothing when wrong:
%
%     1. BYTE 2 (the source) MUST BE ZERO. Trellis's replies carry 150 (its own
%        processor id) there. Echoing the reply back unchanged makes Trellis see
%        a packet apparently from itself and drop it WITHOUT A WORD IN ITS LOG.
%        Real xippmex writes have 0 here - that is how this was found.
%     2. THE STATUS MUST ACTUALLY CHANGE. Writing 'recording' while already
%        recording is refused: "Change request ignored - File Save is active and
%        this prop is a Trial Desc but status did not change".
%     3. THE START TIME (bytes 75-78) MUST BE ZERO, meaning "now". Echoing the
%        stale timestamp from the read makes Trellis try to start in the past:
%        "Could not start recording at specified time [N] ... mRecord[true]
%        mRecIsOk[false]". It sets the record flag and then aborts the segment,
%        so it looks like the command was ignored when it was really accepted
%        and then failed.
%
%   Field map, established by diffing 198 properties across a GUI record/stop
%   cycle and confirmed against Trellis.ini:
%       byte 63  (offset 62)  status: 1 = stopped, 2 = recording, 4 = starting
%       int32 49 (offset 48)  next file number
%       int32 45 (offset 44)  auto-increment flag
%       bytes 75-78 (off 74)  start time; 0 = start immediately
%       offset 118            file base, NUL-terminated
%   Every other byte is passed back untouched, so settings this code does not
%   understand cannot be clobbered.
%
%   See also trellisTrial, findTrellis, trellisOperator.

if nargin < 1 || isempty(action),     action = 'status'; end
if nargin < 2,                        filebase = ''; end
if nargin < 3 || isempty(operAddr),   operAddr = trellisOperator(); end
if nargin < 4 || isempty(timeoutSec), timeoutSec = 4; end

PROC_FILESAVE = 150;
PROP_FILESAVE = 32767;
SRC_IX        = 2;     % 1-based: the source byte, must be 0 on a write
STATUS_IX     = 63;    % 1-based: 1 stopped / 2 recording / 4 starting
NUMBER_IX     = 49;    % 1-based: int32 next file number
TIME_IX       = 75;    % 1-based: int32 start time, 0 = now
PATH_OFF      = 118;   % 0-based offset of the file base

switch lower(action)
    case {'start','record','recording'}, want = 2;
    case {'stop','stopped'},             want = 1;
    case {'status','read',''},           want = [];
    otherwise
        error('trellisRecord:badAction', ...
            'action must be start, stop or status (got ''%s'').', action);
end

req = uint8([3 0 0 0 0 0 0 0 PROC_FILESAVE 0 0 0]);
req(11) = uint8(bitand(PROP_FILESAVE, 255));
req(12) = uint8(bitshift(PROP_FILESAVE, -8));

% One connection, reused across calls - see trellisConn for why opening one per
% call leaked the rig to a standstill. If the cached connection has gone stale
% (Trellis restarted between trials, say) the first exchange returns nothing;
% drop it and rebuild once before giving up.
prop = uint8([]);
for attempt = 1:2
    c = trellisConn(operAddr, timeoutSec);
    try
        write(c, req);
        prop = iReadProp(c, timeoutSec);
    catch
        prop = uint8([]);
    end
    if ~isempty(prop), break, end
    trellisConn('close');
end
if isempty(prop)
    error('trellisRecord:noReply', ...
        'Trellis at %s did not return its trial descriptor.', operAddr);
end

if ~isempty(want)
    have = double(prop(STATUS_IX));
    changingState = (have ~= want);

    if changingState || ~isempty(filebase)
        newProp = prop;
        newProp(SRC_IX)    = 0;          % (1) a write comes from source 0
        newProp(STATUS_IX) = uint8(want);
        newProp(TIME_IX:TIME_IX+3) = 0;  % (3) start now, not at a stale time

        if ~isempty(filebase)
            newProp = iSetPath(newProp, PATH_OFF, filebase);
        end

        write(c, newProp);
        pause(0.8);                      % Trellis opens files before it reports
        write(c, req);
        ack = iReadProp(c, timeoutSec);
        if ~isempty(ack), prop = ack; end
    end
end

info = iDescribe(prop, PATH_OFF, STATUS_IX, NUMBER_IX);

if ~isempty(want) && info.code ~= want
    warning('trellisRecord:didNotTake', ...
        ['Asked Trellis at %s for ''%s'' but it reports ''%s''.\n' ...
         '    Check the newest log in ~/Trellis/logFiles for the reason;\n' ...
         '    "mRecIsOk[false]" there means the recording aborted after starting.'], ...
        operAddr, action, info.status);
end
end

% ------------------------------------------------------------------------
function p = iReadProp(c, timeoutSec)
buf = uint8([]);
t0 = tic;
while toc(t0) < timeoutSec
    n = c.NumBytesAvailable;
    if n > 0
        buf = [buf, uint8(read(c, n))]; %#ok<AGROW>
        p = iFindProp(buf);
        if ~isempty(p), return, end
    end
    pause(0.05);
end
p = iFindProp(buf);
end

function p = iFindProp(buf)
p = uint8([]);
if numel(buf) < 888, return, end
for i = 1:(numel(buf) - 887)
    if buf(i) == 222 && buf(i+8) == 150 && buf(i+10) == 255 && buf(i+11) == 127
        p = buf(i:i+887);
        return
    end
end
end

function p = iSetPath(p, pathOff, newPath)
% Replace the NUL-terminated file base in place. The size of the surrounding
% buffer is not documented, so refuse to write a longer string than the one
% already there rather than risk overrunning the next field.
newPath = char(newPath);
old = p(pathOff+1:end);
z = find(old == 0, 1, 'first');
if isempty(z)
    error('trellisRecord:noPath', 'Could not find the file base in the descriptor.');
end
oldLen = z - 1;
% 120 characters were written and read back intact on Trellis 1.14.4.41, and the
% next string field in the descriptor does not begin until offset 631, so the
% buffer is comfortably larger than any real path. The cap is what was actually
% tested, not a guess - raise it only after testing further.
MAXPATH = 120;
if numel(newPath) > MAXPATH
    error('trellisRecord:pathTooLong', ...
        ['File base is %d characters; %d is the tested limit for Trellis''s\n' ...
         '    descriptor buffer. Shorten the directory or the subject name.'], ...
        numel(newPath), MAXPATH);
end
p(pathOff+1 : pathOff+max(oldLen, numel(newPath)) + 1) = 0;   % clear the old string
p(pathOff+1 : pathOff+numel(newPath)) = uint8(newPath);
end

function info = iDescribe(p, pathOff, statusIx, numberIx)
code = double(p(statusIx));
switch code
    case 1, st = 'stopped';
    case 2, st = 'recording';
    case 4, st = 'starting';
    otherwise, st = 'unknown';
end
tail = p(pathOff+1:end);
z = find(tail == 0, 1, 'first');
if isempty(z), fb = ''; else, fb = char(tail(1:z-1)); end
num = double(typecast(uint8(p(numberIx:numberIx+3)), 'int32'));
info = struct( ...
    'status',   st, ...
    'code',     code, ...
    'filebase', fb, ...
    'dir',      regexprep(fb, '[/\\][^/\\]*$', ''), ...
    'number',   num, ...
    'incr_num', num);   % xippmex's name for the same thing; MHost2 reads this
end

