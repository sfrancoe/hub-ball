// A fully downloaded but invalid observation must not poison a retry cache.
export class InvalidDataset extends Error {
  constructor(message,diagnostic) {super(message);if(diagnostic)this.diagnostic=diagnostic;}
}

export class InvalidUpstream extends Error {
  constructor(message,diagnostic) {super(message);this.diagnostic=diagnostic;}
}

const messages=new Set(['Invalid shared game identity','Invalid shared player identity','Incomplete league roster',
  'Wrong team-summary scope','Missing pagination termination','Invalid pagination cursor',
  'Wrong prepared biography','Invalid career biography','Invalid career coverage','Invalid hockey season scope']);
const fields=new Set(['sport','rowIndex','rowCount','id','homeTeam','awayTeam','expectedSeason','actualSeason',
  'expectedTeam','actualTeam','postseason','postseasonType','seasonType','missingTeams','duplicateID','invalidID',
  'invalidTime','invalidName','unknownTeams','sameTeam','requestedPageSize','returnedPageSize','nextCursorType',
  'metaHasNextCursor','nextCursor','cursorAlreadySeen','expectedPlayer','actualPlayer','hasTeams','invalidSeasons',
  'duplicateName','wrongSeason','wrongPostseason']);
const strings=new Set(['nba','nfl','mlb','nhl','regular','postseason','spring_training',
  'number','string','boolean','object','undefined']);
// Persist only known error reasons and explicitly selected primitive scope data.
// Never retain arbitrary upstream errors, URLs, rows, headers or player names.
export function refreshFailureDescription(error) {
  if(!(error instanceof InvalidDataset||error instanceof InvalidUpstream)||!messages.has(error.message)||!error.diagnostic)
    return 'Refresh failed';
  const safe={};
  for(const [key,value] of Object.entries(error.diagnostic)) {
    if(!fields.has(key))continue;
    if(value===null||typeof value==='boolean'||Number.isSafeInteger(value))safe[key]=value;
    else if(typeof value==='string'&&strings.has(value))safe[key]=value;
    else if(Array.isArray(value)&&value.every(Number.isSafeInteger))safe[key]=value.slice(0,16);
  }
  return ('Validation: '+error.message+' '+JSON.stringify(safe)).slice(0,512);
}
