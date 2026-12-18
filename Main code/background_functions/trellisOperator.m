function addr = trellisOperator(newAddr)
%TRELLISOPERATOR The address of the Trellis instance MHost2 is controlling.
%
%   addr = trellisOperator()        current address
%   trellisOperator('192.168.42.2') set it (findTrellis/startup does this)
%   trellisOperator('')             forget it, so the next call re-resolves
%
%   Cached in a persistent so discovery runs once per session. Falls back to
%   [nip] operator= in RigConfig.ini, then to 192.168.42.6 (Trellis on rig2).
%
%   See also findTrellis, trellisTrial, xippmexConnect.

persistent chosen

if nargin > 0
    if isempty(newAddr), chosen = ''; else, chosen = char(newAddr); end
end

if isempty(chosen)
    chosen = '192.168.42.6';
    try
        ini = rigIni('config');
        if ini.IsSections('nip')
            v = ini.GetValues('nip', 'operator');
            if ~isempty(v), chosen = char(string(v)); end
        end
    catch
    end
end

addr = chosen;
end
