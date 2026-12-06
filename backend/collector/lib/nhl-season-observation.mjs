import {createHash} from 'node:crypto';

// BALLDONTLIE returns both partial and final 2025 regular-season observations for
// Ethen Frank. Only this exact historical response has been independently checked
// against the NHL's official 2025-26 line. Select existing provider rows unchanged;
// a new source value, scope, shape or conflict must still fail normal validation.
// The fixture records every field comparison, including rate/display precision.
const INPUT='938da33a816cd96e024c1571887fee8c9cebc41d66096c19398ad6af2ccad903',OUTPUT='a33e4eb345a75bcde78d93c3bec4563fc7a40e943712d4e89a41e08eafc15818';
const SELECTED=new Set([
  '18ec9e9112b44cdad6f59cef9da53bb7619c97c8d312735a4ac81a9cdc5d82db',
  '105b25939408f2c281f43d16e2d0c1ae7318628f745654d880d90a25cdcc6489',
  'be20cc42cb5301aacdcfc24d2c3a1a60af5dcece5b612d43c1566eb0a0598edc',
  '38e4a5e4ced7b64bffec8feb14a0b92567660b239400b1b53223d90266fab529',
  '8d1d84566e662172ee46640c79d8dab33eaaa718ec1a22c5bcfa048ea3335e1b',
  '2d960aebc47757852e16e15b3cd21604f2769cec31820cd17652436e91bc1506',
  '712be0cdad0b06dc5b58f99301c51564965feed516af8d57c9dfd83369df9cf2',
  '88d282009ef771b29be924fae3c94fc79b8d51550e38cbf1cccb174b40330d6c',
  'ee19ff096686f7901141beb972a7daa825c54b7bfd5b8d501463ddaa9ac26c27',
  '05316ea8d376d9292a4c6b0f788d3e67be5024019d4eb252dd32542db5862bc2',
  'b1dd416abb1b026c2ed68f1f62c4e54b5f7ec5cc9ddbf96b90ad5ebc2438af83',
  'bca0c1018595ce87bda1bdbdb5c300febf48f1a0bdd4d051843bff1b353ec4d5',
  'c9e3b15938880a95568de08e06bae42ce44bcf7319e88293eea2c542d663aea0',
  '9d8a4168feb373e1a2fc79d58f0680b766f439e2862f4ca53a544baca5dd7153',
  'eac95e403b41af31649a4a6bf4478fe1d267ca0222524ef3234cdd2678c2ba4d',
  '9b47641ed7dc7f92c9c379d607c91fcacdaf8cc0a29a600ed0eba042b89d8d33',
  '4ae328ddb9916558cfecda348e173c8e6d3246853c452358a280be2a0c4a2514',
  'b750a2ce43c6f0ab0ae3c59e68d21748931daad63887e47fe9e3427cb8d6d4f6',
  'bb1327edf2c67866e12b4e02a35acd2bce55c80ba63128184833799ae0cc412c'
]);
const hash=value=>createHash('sha256').update(value).digest('hex');
const rowKey=row=>JSON.stringify([row.name,row.value]);
const digest=rows=>hash(JSON.stringify(rows.map(rowKey).sort()));

export function verifiedNhlSeasonObservation(rows,{player,season,phase}) {
  const unchanged=()=>({rows,correction:null});
  if(player!==820||season!==2025||phase!=='regular'||!Array.isArray(rows)||rows.length!==38)return unchanged();
  if(rows.some(row=>!row||typeof row!=='object'||Array.isArray(row)||Object.keys(row).length!==2||
    !Object.hasOwn(row,'name')||!Object.hasOwn(row,'value')||typeof row.name!=='string'||
    typeof row.value!=='number'||!Number.isFinite(row.value)))return unchanged();
  if(digest(rows)!==INPUT)return unchanged();
  const selected=new Map();
  for(const row of rows)if(SELECTED.has(hash(rowKey(row)))) {
    if(selected.has(row.name)&&rowKey(selected.get(row.name))!==rowKey(row))return unchanged();
    selected.set(row.name,row);
  }
  const observed=[...selected.values()].sort((a,b)=>a.name.localeCompare(b.name));
  if(observed.length!==19||digest(observed)!==OUTPUT)return unchanged();
  if(Object.hasOwn(rows,'fetchStartedAt'))Object.defineProperty(observed,'fetchStartedAt',{value:rows.fetchStartedAt});
  return {rows:observed,correction:{rule:'bdl-nhl-820-2025-regular-20261118',inputDigest:INPUT,selectedDigest:OUTPUT,
    verificationSource:'https://api-web.nhle.com/v1/player/8483573/landing',verifiedAt:'2026-11-18'}};
}
