import json, urllib.request, urllib.parse, concurrent.futures as cf

def search(q):
    url = ("https://www.jiosaavn.com/api.php?__call=search.getResults&_format=json"
           "&_marker=0&api_version=4&ctx=web6dot0&n=3&p=1&q=%s" % urllib.parse.quote(q))
    try:
        req = urllib.request.Request(url, headers={"Accept":"application/json"})
        d = json.load(urllib.request.urlopen(req, timeout=20))
    except Exception as e:
        return (q, None, None, False, "ERR")
    res = d.get("results") or []
    if not res:
        return (q, None, None, False, "NO_RESULT")
    r = res[0]; info = r.get("more_info") or {}
    pa = ((info.get("artistMap") or {}).get("primary_artists") or [{}])
    artist = pa[0].get("name") if pa else "?"
    playable = bool(info.get("encrypted_media_url"))
    title = r.get("title") or ""
    return (q, title, artist, playable, "OK")

KW = """kesariya|jiya dhadak dhadak|brown munde|naatu naatu|rowdy baby|butta bomma|blinding lights|shape of you
manike mage hithe|pasoori|kabhi kabhi aditi|why this kolaveri|tum hi ho|channa mereya|gerua|malang title
apna bana le|o bedardeya|heeriye jasleen|chaleya|tere vaaste|what jhumka|phir aur kya chahiye|satranga
arijit tum kya mile|maan meri jaan|excuses ap dhillon|with you ap dhillon|obsessed riar|softly karan aujla
tauba tauba|aaj ki raat|husn anuv jain|jo tum mere ho|sajni arijit|ordinary badshah|chan sifar|players ranj
raataan lambiyan|mann bharrya|pachtaoge|filhall|bekhayali|tera ban jaunga|shayad|dil bechara|makhna
lut gaye|ranjha shershaah|man meri jaan king|maiyya yashoda|kacha badam|lehanga jass manak|prada
laung laachi|qismat|dilliwaali girlfriend|badtameez dil|balam pichkari|kar gayi chull|gallan goodiyaan
london thumakda|nashe si chadh gayi|the breakup song|kala chashma|tamma tamma|humma humma|urvashi
vaathi coming|arabic kuthu|jai ho|munbe vaa|munnaeru vaalibaa|vinnaithaandi varuvaayaa|nenjukkul peidhidum
enna solla|thalli pogathey|mpersum poove|kaathu vaakula|samajavaragamana|inkem inkem|nuvve nuvve
ramuloo ramulaa|oo antava|srivalli|dosti kgf|komuram bheemudo|mind block|saami saami|kurchi madathapetti
jragada|nee kannu neeli|guleba|adiye|maruvaarthai|kannaana kanne|dandelion kannada|belageddu|neenu naanu
dime kannada|malare|jimikki kammal|entharo|manasilaayo|thaikkudam|kudukku|akkam pakkam|darshana
bhojpuri lollipop lagelu|raja raja kareja|gori tori chunari|holi mein jab lifafa|nathuniya
sunny sunny|desi kalakaar|abhi toh party|party all night|char baj gaye|proper patola|high rated gabru
suit suit|coca cola|morni banke|dilbar dilbar|garmi|aankh maarey|zingaat|deva deva|apna time aayega
mere gully mein|azadi divine|jugnu badshah|paani paani|genda phool|dance ka bhoot|besharam rang|jhoome jo pathaan
manwa laage|galliyan|banjaara|sun raha hai|hamari adhuri kahani|agar tum saath ho|ae dil hai mushkil
enna sona|humdard|muskurane ki wajah|zaalima|hawayein|nashe si|dekhte dekhte|mere sohneya|ghungroo
first class kalank|ghar more pardesiya|ve maahi|kalank title|bolna|hamdard|main tera boyfriend|cutiepie
bom diggy|bandeya|khairiyat|kaun tujhe|pehla nasha|tum se hi|kabira|ilahi|patakha guddi|nadaan parindey
give me some sunshine|behti hawa sa tha woh|zoobi doobi|papa kehte hain|ek ladki ko dekha|pehla nasha jo jeeta
chura liya|dum maro dum|mera joota hai japani|lag jaa gale|pyar hua ikrar hua|mere sapno ki rani
roop tera mastana|kabhi kabhie mere dil|tere bina zindagi|main shayar to nahin|yeh shaam mastani
o saathi re|tum aa gaye ho|kabhi kabhi mere dil mein|neele neele ambar par|dil dhoondta hai
tujhse naraz nahi zindagi|zindagi kaisi hai paheli|kahin door jab din|musafir hoon yaaron
perfect ed sheeran|photograph|thinking out loud|stay kid laroi|as it was harry|flowers miley
levitating dua lipa|dont start now|watermelon sugar|senorita|closer chainsmokers|faded alan walker
counting stars|believer imagine|shape of my heart|see you again|love yourself|sorry justin|despacito
uptown funk|hello adele|rolling in the deep|someone you loved|memories maroon|sugar maroon
bhajan hanuman chalisa|achyutam keshavam|shree ram bhajan|krishna govind|om jai jagdish|gayatri mantra
mahadeva shiv|ganesh vandana|jai jai shiv shankar|tu pyar ka sagar|itni shakti hamein dena
teri deewani kailash|chaudhary amit trivedi|nit khair manga|allah hoo|damadam mast qalandar|dama dam
tose naina|iktara|kun faya kun|maula mere|arziyan|piya haji ali|khwaja mere khwaja|bhar do jholi""".strip()

kws = [k.strip() for line in KW.split("\n") for k in line.split("|") if k.strip()]
print("keywords:", len(kws))
SUS = ("unplugged","reprise","remix","cover","lofi","slowed","reverb","instrumental","karaoke","recreated","version")
found=play=0; misses=[]; suspicious=[]
with cf.ThreadPoolExecutor(max_workers=12) as ex:
    for q,title,artist,playable,status in ex.map(search, kws):
        if status=="OK": found+=1
        else: misses.append((q,status)); continue
        if playable: play+=1
        else: misses.append((q,"NO_AUDIO"))
        tl=(title or "").lower()
        if any(s in tl for s in SUS):
            suspicious.append((q, title, artist))
print(f"\nRESULT over {len(kws)} keywords:")
print(f"  found on JioSaavn : {found}/{len(kws)}  ({100*found//len(kws)}%)")
print(f"  playable (audio)  : {play}/{len(kws)}  ({100*play//len(kws)}%)")
print(f"  misses/no-audio   : {len(misses)}")
for q,s in misses[:40]: print(f"     - {q}  [{s}]")
print(f"\n  suspicious top-result (cover/remix/etc — app's strictLength should reject on YouTube plays): {len(suspicious)}")
for q,t,a in suspicious[:30]: print(f"     ! '{q}' -> {t!r} — {a}")
