import SwiftUI

/// Short built-in guides for people who have never used a terminal.
struct GuidesView: View {
    struct Guide: Identifiable {
        let id: String
        let title: String
        let symbol: String
        let body: String
    }

    static let guides: [Guide] = [
        Guide(id: "first-app", title: "Your first app with Claude Code", symbol: "sparkles", body: """
        1. Open **Recipes**, select **Claude Code**, then tap **Run in New Tab**. Installation takes a few minutes the first time.
        2. When it says *Claude Code is ready*, type these lines in the terminal, pressing Return after each:

        `mkdir -p ~/projects/my-app && cd ~/projects/my-app`

        `claude`

        3. Choose how to sign in. Pocketbox opens the sign-in page in a Safari sheet or the Safari app, depending on **Settings > Links**. If the page gives you a code, copy it, return to the terminal and tap **Paste** on the key bar.
        4. Describe what you want, for example: *Make a small to-do list web page with Vite and React, and start the dev server.*
        5. When Pocketbox shows the server banner, tap **Open**.

        Tip: on iPad, put Pocketbox and Safari side by side with Split View so both stay active.
        """),
        Guide(id: "safari", title: "Open your app in Safari", symbol: "safari", body: """
        Programs inside Pocketbox can start web servers. Pocketbox notices them and lists them in **Dashboard > Servers**.

        - Tap **Open** to see the page in Safari at `http://localhost:PORT`.
        - Servers keep running while Pocketbox is open. To keep them running while you use Safari, turn on the **Session Journal** (Settings > Background), or use Split View on iPad.
        - To open a server from another device on the same Wi-Fi, start it on all interfaces, for example `npm run dev -- --host 0.0.0.0`, then use **Show QR Code**.
        """),
        Guide(id: "files", title: "Get your files out", symbol: "folder", body: """
        Everything in `~/projects` is a normal folder on your iPhone or iPad.

        - In the **Files** app, open **On My iPhone** or **On My iPad**, then **Pocketbox > Projects**.
        - In Pocketbox's **Files** tab, long-press a file or folder and choose **Share** to AirDrop it, save it to iCloud Drive, or send it. Folders are zipped for you.
        - Import files with the **+** button, or drag them in on iPad.
        - Use git to push to GitHub: run the **Git identity and SSH key** recipe first.
        """),
        Guide(id: "basics", title: "Terminal basics", symbol: "terminal", body: """
        The terminal is where you type commands. Press Return to run one.

        - `ls` lists files, `cd folder` goes into a folder, `cd ..` goes back up.
        - `pwd` shows where you are. `~` means your home folder.
        - **Ctrl-C** (the `^C` key above the keyboard) stops the running program.
        - Press **↑** to bring back the last command.
        - Long-press keys on the key bar for alternates: `/` gives `\\`, `-` gives `_`.
        - Tap the clipboard on the key bar to **Paste**.
        - **Bolt** on the key bar opens your saved snippets. **⌘K** on a keyboard opens the command palette.
        - Pinch the terminal to change the text size.
        """),
        Guide(id: "install", title: "Install more software", symbol: "shippingbox", body: """
        Pocketbox runs Alpine Linux. Install packages with:

        `apk add PACKAGE`

        Search with `apk search NAME`. Node packages work with `npm install`, Python packages with `pip install` (run the Python recipe first).

        Everything runs through an interpreter, so heavy builds are slower than on a computer. Start with small projects.
        """),
    ]

    var body: some View {
        List(Self.guides) { guide in
            NavigationLink {
                ScrollView {
                    Text(LocalizedStringKey(guide.body))
                        .frame(maxWidth: 640, alignment: .leading)
                        .padding()
                        .textSelection(.enabled)
                }
                .navigationTitle(guide.title)
                .navigationBarTitleDisplayMode(.inline)
            } label: {
                Label(guide.title, systemImage: guide.symbol)
            }
        }
        .navigationTitle("Guides")
    }
}
