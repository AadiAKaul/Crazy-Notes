# Crazy Notes

- Whenever you work on Crazy Notes, keep the local README and the Notion README in sync. Update both with the same wording, features, benefits, instructions, and current screenshots. Use relative image paths locally and upload the same images to Notion.
- Keep both READMEs accessible to nontechnical readers. Explain the purpose, how to start, what each feature does, and why it helps. Use screenshots from the running app and keep sample notes separate from personal data.
- The Notion README is at https://app.notion.com/p/42974f89e4f881308433e6cd0c58f162. The app brief and mockups are under https://app.notion.com/p/42974f89e4f881848322e55bfa63affc.
- Use the shared CrazyNotes Xcode scheme with the My Mac destination. UI tests use isolated storage and must leave the normal library alone.
- After testing, remove generated Xcode builds, test results, and isolated test data. Keep generated test files out of Git.
