# The harness's copy of LiveActivities.swift: ShotContext stands in for ActivityViewContext, and the
# ActivityConfiguration (which only the system can drive) is dropped.
import sys, re
src, dst = sys.argv[1], sys.argv[2]
s = open(src).read()
start = s.index('struct KinwallLiveActivity: Widget {')
end = s.index('\n}\n', start) + 3 # the end of that struct
s = s[:start] + s[end:]
s = s.replace('ActivityViewContext<KinwallActivityAttributes>', 'ShotContext').replace('import KinwallKit\n', '')
s += '''
struct ShotContext { let attributes: KinwallActivityAttributes; let state: KinwallActivityAttributes.ContentState; var isStale = false }
'''
open(dst, 'w').write(s)
