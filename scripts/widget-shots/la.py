# The harness's copy of LiveActivities.swift: ShotContext stands in for ActivityViewContext, and the
# ActivityConfiguration (which only the system can drive) is dropped.
import sys, re
src, dst = sys.argv[1], sys.argv[2]
s = open(src).read()
start = s.index('struct ActivityCard {')
end = s.index('\n}\n', s.index('struct KinwallLiveActivity: Widget {')) + 3 # the end of that struct
s = s[:start] + s[end:]
s = s.replace('ActivityCard', 'ShotContext').replace('import KinwallKit\n', '')
s += '''
struct ShotContext { let attributes: KinwallActivityAttributes; let state: KinwallActivityAttributes.ContentState; var isStale = false }
'''
open(dst, 'w').write(s)
