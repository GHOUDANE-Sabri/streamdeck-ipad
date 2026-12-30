import hashlib,json,sys,os
d,n=sys.argv[1],int(sys.argv[2]);F=['serveur.ps1','page.html','icones.js','qr.js','icone.png','touches-depart.json']
json.dump({'version':n,'fichiers':{f:hashlib.sha256(open(os.path.join(d,f),'rb').read()).hexdigest().upper() for f in F}},open(os.path.join(d,'version.json'),'w'),indent=1)
