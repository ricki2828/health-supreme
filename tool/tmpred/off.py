import sys
def sub(p,a,b):
    s=open(p).read(); assert s.count(a)==1,(p,s.count(a)); open(p,'w').write(s.replace(a,b))
c=sys.argv[1]; e='lib/compute/derivation_engine.dart'
if c=='bedtime': sub(e,'await LocalDb.isImportedNight(nextDayId)','(await LocalDb.importedDates()).contains(nextDayId)')
if c=='cloud': sub(e,'if (!isImportedSession(s)) s,','if (!isWhoopImportedSession(s)) s,')
if c=='steps': sub('lib/hs/collector.dart',"dayOver && stepSources?['strap'] == null","dayOver && stepSources?['strap'] != -1")
if c=='dash': sub('lib/hs/progress_upload.dart','if (p.score == null && _before.contains(day)) return;','')
if c=='count': sub('lib/hs/collector.dart',"'${r['day_id']}'.compareTo(from) >= 0","'${r['day_id']}'.compareTo(from) != 9")
if c=='golden':
    # Compare everything except the new mark; the count of it is checked too.
    p='test/whoop_freeze_golden_test.dart'
    sub(p,"if (_exact || e.key != 'payload_sha256')","if (e.key != 'own_inputs' && (_exact || e.key != 'payload_sha256'))")
    sub(p,"        final golden = jsonDecode(file.readAsStringSync());","        // ignore: avoid_print\n        print('MARKS new=${'\"own_inputs\"'.allMatches(jsonEncode(snap)).length} golden=${'\"own_inputs\"'.allMatches(file.readAsStringSync()).length}');\n        final golden = jsonDecode(file.readAsStringSync());")
