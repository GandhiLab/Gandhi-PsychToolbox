function [found, details] = findTrellis(candidates, quickTimeout)
%FINDTRELLIS Find which machines are running Trellis's XIPP file-save operator.
%
%   found = findTrellis()              probe this subnet's likely hosts
%   found = findTrellis({'192.168.42.2','192.168.42.6'})
%   [found, details] = findTrellis()   details(k).addr / .filebase
%
%   Returns a cell array of addresses that answered as a real Trellis, in
%   probe order. Empty means Trellis is not running anywhere we can see.
%
%   IMPORTANT: this does not merely check that something is listening on 2047.
%   The NIP listens there too. It sends the file-save property request and only
%   counts a host that ANSWERS it, which the NIP does not - so the NIP can never
%   be mistaken for Trellis (a mistake that cost us hours on 2026-12-18: the NIP
%   happily served a stale descriptor that looked like success).
%
%   Two stages, so startup stays quick: a parallel TCP check of port 2047 across
%   all candidates (~1 s for the whole subnet), then the real Trellis probe on
%   just the hosts that are listening.
%
%   See also trellisTrial, trellisOperator.

if nargin < 2 || isempty(quickTimeout), quickTimeout = 1.0; end
if nargin < 1 || isempty(candidates), candidates = iCandidates(); end
if ischar(candidates), candidates = {candidates}; end

found = {};
details = struct('addr', {}, 'filebase', {});

listening = iListeningOn2047(candidates);
if isempty(listening), listening = candidates; end   % scan unavailable: probe all

for i = 1:numel(listening)
    a = listening{i};
    try
        info = trellisTrial(a, quickTimeout, false);   % throwaway, not cached
        if ~isempty(info.filebase)
            found{end+1} = a; %#ok<AGROW>
            details(end+1) = struct('addr', a, 'filebase', info.filebase); %#ok<AGROW>
        end
    catch
        % listening but not answering the file-save probe (the NIP does this)
    end
end
end

function up = iListeningOn2047(cands)
% Parallel port check via bash /dev/tcp. Returns {} if the shell trick is
% unavailable, so the caller falls back to probing everything.
up = {};
try
    cmd = ['printf ''%s\n'' ' sprintf('%s ', cands{:}) ...
           '| xargs -P 32 -I{} sh -c ''timeout 1 bash -c "exec 3<>/dev/tcp/{}/2047" 2>/dev/null && echo {}'''];
    [st, out] = system(cmd);
    if st == 0 || ~isempty(out)
        t = regexp(out, '(\d+\.\d+\.\d+\.\d+)', 'tokens');
        for k = 1:numel(t), up{end+1} = t{k}{1}; end %#ok<AGROW>
        up = unique(up, 'stable');
    end
catch
end
end

function c = iCandidates()
% Our own addresses first (Trellis often runs on the rig itself), then
% reachable neighbours, then the rig's known hosts in case ARP is cold.
c = {};
try
    [st, out] = system('ip -4 -o addr show 2>/dev/null');
    if st == 0
        t = regexp(out, 'inet\s+(\d+\.\d+\.\d+\.\d+)', 'tokens');
        for k = 1:numel(t), c{end+1} = t{k}{1}; end %#ok<AGROW>
    end
catch
end
try
    % skip FAILED/INCOMPLETE neighbours - they are not worth a probe
    [st, out] = system('ip -4 neigh show 2>/dev/null | grep -viE "failed|incomplete"');
    if st == 0
        t = regexp(out, '(\d+\.\d+\.\d+\.\d+)\s', 'tokens');
        for k = 1:numel(t), c{end+1} = t{k}{1}; end %#ok<AGROW>
    end
catch
end
c = [c, {'192.168.42.6', '192.168.42.2', '192.168.42.200'}];
c = unique(c, 'stable');
c(strcmp(c, '127.0.0.1')) = [];      % Trellis binds its LAN IP, never loopback
c(strcmp(c, '192.168.42.1')) = [];   % the NIP - listens on 2047 but is not Trellis
end
