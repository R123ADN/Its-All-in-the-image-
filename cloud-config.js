/* Easy Cab Builder: connection to the shared database (Supabase).
   Fill in the two values from Supabase > Project Settings > API:
     url     = "Project URL"
     anonKey = the "anon public" key (this key is meant to be public; the database's access rules protect the data)
   Leave them empty to keep using this browser's own storage (the old prototype mode).
   Never put the "service_role" key here. */
window.ECB_CLOUD = {
  url: 'https://ttfzfjubgliiszcchhue.supabase.co',
  anonKey: 'sb_publishable_QfbUnjkC2uGP4oBvgC5myA_7_LyDtjx'
};

/* Contact form email (Web3Forms, free). Paste the Access Key that web3forms.com emails to queries@itsonlineportal.co.uk.
   This key is meant to be public: it can only send messages to that one mailbox. Leave empty to only save messages in the portal. */
window.ECB_MAIL = {
  web3formsKey: '0cbcc66c-618f-4f05-9473-90a40b21c118'
};
