# Ziosk Content Publishing

Publishes a tested layout change in two guarded SVN commits:

1. Apply the approved semantic change to the checked-out `.layx` source and commit it.
2. After the user manually generates LayoutComposer artifacts, validate and stage the approved generated files, then commit them with the same approved message.

The plugin never runs LayoutComposer, BuildTool, customer-config publication, or destructive TortoiseSVN reset actions. It requires the user to review and approve each AI-generated operational plan, exact diffs, file lists, and commit message.
