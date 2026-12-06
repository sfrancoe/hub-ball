// A synchronized full-roster career wave needs more than five minutes even at
// the explicit shared-service candidate gate. Leave room for live work too.
export const CAREER_REFRESH_LEAD_SECONDS=900;
export const sharedRefreshLead=(key,nextSeconds)=>Math.max(5,key.startsWith('career-')
  ?Math.min(CAREER_REFRESH_LEAD_SECONDS,nextSeconds/4)
  :Math.min(300,nextSeconds/6));
