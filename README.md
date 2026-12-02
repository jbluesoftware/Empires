# Empires

A mobile app for playing Empires without an adjudicator. The host runs the app; other players join the host's local Wi-Fi game using a phone browser.

## Play a game

1. Connect the host and players to the same Wi-Fi network.
2. In the app, choose **Host Game**, enter the host's name, optionally add a word topic, and choose **Create game**.
3. Give everyone the `http://...` address shown in the app. Open it in a phone browser and enter a name.
4. The host chooses **Begin game** when the roster is ready. Everyone submits one secret word; words are restricted to letters, numbers, and spaces and are uppercased when accepted.
5. Once all words are submitted, the host chooses **Start guessing**. Everyone sees the alphabetized word list and can reveal their own word. The host can force the game to end after two confirmations.
6. After all words are revealed, the host can choose **Return to main menu**. The web game closes; guests wait for the next game and can rejoin with their previous name prefilled.

The displayed address uses the host device's LAN IP and a TCP port in `8080-8095`. It is not `localhost`: on a player's phone, `localhost` would refer to that phone. The game is hosted only while the host app remains on its game screen and the devices can reach one another on the local network.
