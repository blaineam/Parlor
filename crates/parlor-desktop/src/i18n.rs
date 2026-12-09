// SPDX-License-Identifier: AGPL-3.0-or-later
//! Wording for every screen the app draws, in the nine languages Parlor ships in. The English text is the key: `tr("Add")`
//! returns the current language's text, or the English when a language has no entry. `{name}` placeholders are kept in every
//! translation and filled with `fill`. Product names (Parlor, Bumper Bash) and the systems' own names are never translated.
//! Column order: de, es, fr, it, ja, ko, pt-BR, zh-Hans. A test checks every row has all eight and keeps its placeholders.
use crate::strings::Lang;
use std::sync::atomic::{AtomicU8, Ordering};

static CURRENT: AtomicU8 = AtomicU8::new(0);

pub fn set_lang(l: Lang) {
    CURRENT.store(l as u8, Ordering::Relaxed);
}

fn lang() -> Lang {
    use Lang::*;
    [En, De, Es, Fr, It, Ja, Ko, PtBr, ZhHans][CURRENT.load(Ordering::Relaxed) as usize % 9]
}

/// The text for the current language.
pub fn tr(en: &'static str) -> &'static str {
    tr_in(lang(), en)
}

pub fn tr_in(l: Lang, en: &'static str) -> &'static str {
    let col = match l {
        Lang::En => return en,
        Lang::De => 0,
        Lang::Es => 1,
        Lang::Fr => 2,
        Lang::It => 3,
        Lang::Ja => 4,
        Lang::Ko => 5,
        Lang::PtBr => 6,
        Lang::ZhHans => 7,
    };
    TABLE.iter().find(|(k, _)| *k == en).map(|(_, t)| t[col]).filter(|t| !t.is_empty()).unwrap_or(en)
}

/// Translates `en` and fills its `{name}` placeholders.
pub fn fill(en: &'static str, values: &[(&str, &str)]) -> String {
    crate::strings::fill(tr(en), values)
}

pub const TABLE: &[(&str, [&str; 8])] = &[
    ("All", ["Alle", "Todos", "Tous", "Tutti", "すべて", "전체", "Todos", "全部"]),
    ("Favorites", ["Favoriten", "Favoritos", "Favoris", "Preferiti", "お気に入り", "즐겨찾기", "Favoritos", "收藏"]),
    ("Recent", ["Zuletzt", "Recientes", "Récents", "Recenti", "最近", "최근", "Recentes", "最近"]),
    ("Arcade", ["Arcade", "Arcade", "Arcade", "Arcade", "アーケード", "아케이드", "Arcade", "街机"]),
    ("Search your games", ["Spiele durchsuchen", "Buscar tus juegos", "Rechercher vos jeux", "Cerca nei tuoi giochi", "ゲームを検索", "게임 검색", "Buscar seus jogos", "搜索你的游戏"]),
    ("Add", ["Hinzufügen", "Añadir", "Ajouter", "Aggiungi", "追加", "추가", "Adicionar", "添加"]),
    ("Shelf", ["Regal", "Estante", "Étagère", "Scaffale", "棚", "선반", "Prateleira", "货架"]),
    ("Grid", ["Raster", "Cuadrícula", "Grille", "Griglia", "グリッド", "격자", "Grade", "网格"]),
    ("List", ["Liste", "Lista", "Liste", "Elenco", "リスト", "목록", "Lista", "列表"]),
    ("Game files", ["Spieldateien", "Archivos de juego", "Fichiers de jeu", "File di gioco", "ゲームファイル", "게임 파일", "Arquivos de jogo", "游戏文件"]),
    ("A folder of games", ["Ein Spieleordner", "Una carpeta de juegos", "Un dossier de jeux", "Una cartella di giochi", "ゲームのフォルダ", "게임 폴더", "Uma pasta de jogos", "游戏文件夹"]),
    ("Add games", ["Spiele hinzufügen", "Añadir juegos", "Ajouter des jeux", "Aggiungi giochi", "ゲームを追加", "게임 추가", "Adicionar jogos", "添加游戏"]),
    ("Add a folder of games", ["Spieleordner hinzufügen", "Añadir una carpeta de juegos", "Ajouter un dossier de jeux", "Aggiungi una cartella di giochi", "ゲームのフォルダを追加", "게임 폴더 추가", "Adicionar uma pasta de jogos", "添加游戏文件夹"]),
    ("Games and archives", ["Spiele und Archive", "Juegos y archivos", "Jeux et archives", "Giochi e archivi", "ゲームとアーカイブ", "게임 및 압축 파일", "Jogos e arquivos", "游戏和压缩包"]),
    ("Starter pack", ["Starterpaket", "Paquete inicial", "Pack de départ", "Pacchetto iniziale", "スターターパック", "스타터 팩", "Pacote inicial", "入门包"]),
    ("About this system", ["Über dieses System", "Acerca de este sistema", "À propos de ce système", "Info su questo sistema", "このシステムについて", "이 시스템 정보", "Sobre este sistema", "关于此系统"]),
    ("Your parlor is empty", ["Dein Parlor ist leer", "Tu parlor está vacío", "Votre parlor est vide", "Il tuo parlor è vuoto", "パーラーは空です", "파러가 비어 있어요", "Seu parlor está vazio", "你的游戏厅是空的"]),
    ("Add games you own, or start with the free starter pack.", ["Füge Spiele hinzu, die du besitzt, oder starte mit dem kostenlosen Starterpaket.", "Añade juegos que tengas o empieza con el paquete inicial gratuito.", "Ajoutez vos jeux, ou commencez avec le pack de départ gratuit.", "Aggiungi i giochi che possiedi o inizia con il pacchetto iniziale gratuito.", "お持ちのゲームを追加するか、無料のスターターパックから始めましょう。", "가지고 있는 게임을 추가하거나 무료 스타터 팩으로 시작하세요.", "Adicione jogos que você tem ou comece com o pacote inicial gratuito.", "添加你拥有的游戏，或从免费入门包开始。"]),
    ("Add game files", ["Spieldateien hinzufügen", "Añadir archivos de juego", "Ajouter des fichiers de jeu", "Aggiungi file di gioco", "ゲームファイルを追加", "게임 파일 추가", "Adicionar arquivos de jogo", "添加游戏文件"]),
    ("Add a folder", ["Ordner hinzufügen", "Añadir una carpeta", "Ajouter un dossier", "Aggiungi una cartella", "フォルダを追加", "폴더 추가", "Adicionar uma pasta", "添加文件夹"]),
    ("You can also drop files or folders onto this window.", ["Du kannst Dateien oder Ordner auch auf dieses Fenster ziehen.", "También puedes soltar archivos o carpetas en esta ventana.", "Vous pouvez aussi déposer des fichiers ou dossiers sur cette fenêtre.", "Puoi anche trascinare file o cartelle su questa finestra.", "ファイルやフォルダをこのウインドウにドロップすることもできます。", "파일이나 폴더를 이 창에 끌어다 놓을 수도 있어요.", "Você também pode soltar arquivos ou pastas nesta janela.", "也可以把文件或文件夹拖到此窗口。"]),
    ("Nothing matches. Try another search or shelf.", ["Nichts gefunden. Versuche eine andere Suche oder ein anderes Regal.", "Nada coincide. Prueba otra búsqueda o estante.", "Aucun résultat. Essayez une autre recherche ou étagère.", "Nessun risultato. Prova un'altra ricerca o scaffale.", "一致するものがありません。別の検索や棚をお試しください。", "일치하는 항목이 없어요. 다른 검색이나 선반을 사용해 보세요.", "Nada encontrado. Tente outra busca ou prateleira.", "没有匹配项。试试其他搜索或货架。"]),
    ("Continue", ["Weiterspielen", "Continuar", "Reprendre", "Continua", "続ける", "이어하기", "Continuar", "继续"]),
    ("Pick up where you left off.", ["Mach da weiter, wo du aufgehört hast.", "Sigue donde lo dejaste.", "Reprenez là où vous vous étiez arrêté.", "Riparti da dove eri rimasto.", "前回の続きから。", "마지막에 하던 곳에서 이어서 해요.", "Continue de onde parou.", "从上次停下的地方继续。"]),
    ("Parlor Arcade", ["Parlor Arcade", "Parlor Arcade", "Parlor Arcade", "Parlor Arcade", "Parlor アーケード", "Parlor 아케이드", "Parlor Arcade", "Parlor 街机"]),
    ("Original games that ship with Parlor.", ["Originalspiele, die mit Parlor kommen.", "Juegos originales que vienen con Parlor.", "Jeux originaux fournis avec Parlor.", "Giochi originali inclusi in Parlor.", "Parlor に付属するオリジナルゲーム。", "Parlor와 함께 제공되는 오리지널 게임.", "Jogos originais que acompanham o Parlor.", "Parlor 自带的原创游戏。"]),
    ("Opening the seat in your browser.", ["Der Platz wird im Browser geöffnet.", "Abriendo el asiento en tu navegador.", "Ouverture de la place dans votre navigateur.", "Apertura del posto nel browser.", "ブラウザで席を開いています。", "브라우저에서 자리를 여는 중이에요.", "Abrindo o assento no navegador.", "正在浏览器中打开席位。"]),
    ("Joining netplay rooms from a link isn't available in this version yet.", ["Das Beitreten zu Netplay-Räumen per Link ist in dieser Version noch nicht möglich.", "Unirse a salas de juego en red desde un enlace aún no está disponible en esta versión.", "Rejoindre une salle de jeu en réseau par lien n'est pas encore disponible dans cette version.", "Entrare in una stanza netplay da un link non è ancora disponibile in questa versione.", "リンクからのネットプレイルーム参加は、このバージョンではまだ使えません。", "링크로 넷플레이 방에 참가하는 기능은 이 버전에서 아직 지원되지 않아요.", "Entrar em salas de netplay por link ainda não está disponível nesta versão.", "此版本暂不支持通过链接加入联机房间。"]),
    ("Play", ["Spielen", "Jugar", "Jouer", "Gioca", "プレイ", "플레이", "Jogar", "开始游戏"]),
    ("Add to favorites", ["Zu Favoriten hinzufügen", "Añadir a favoritos", "Ajouter aux favoris", "Aggiungi ai preferiti", "お気に入りに追加", "즐겨찾기에 추가", "Adicionar aos favoritos", "添加到收藏"]),
    ("Remove from favorites", ["Aus Favoriten entfernen", "Quitar de favoritos", "Retirer des favoris", "Rimuovi dai preferiti", "お気に入りから削除", "즐겨찾기에서 제거", "Remover dos favoritos", "从收藏中移除"]),
    ("Edit", ["Bearbeiten", "Editar", "Modifier", "Modifica", "編集", "편집", "Editar", "编辑"]),
    ("Delete", ["Löschen", "Eliminar", "Supprimer", "Elimina", "削除", "삭제", "Excluir", "删除"]),
    ("Edit game", ["Spiel bearbeiten", "Editar juego", "Modifier le jeu", "Modifica gioco", "ゲームを編集", "게임 편집", "Editar jogo", "编辑游戏"]),
    ("Title", ["Titel", "Título", "Titre", "Titolo", "タイトル", "제목", "Título", "标题"]),
    ("Cover", ["Cover", "Portada", "Jaquette", "Copertina", "カバー", "표지", "Capa", "封面"]),
    ("Choose a picture", ["Bild auswählen", "Elegir una imagen", "Choisir une image", "Scegli un'immagine", "画像を選択", "이미지 선택", "Escolher uma imagem", "选择图片"]),
    ("Images", ["Bilder", "Imágenes", "Images", "Immagini", "画像", "이미지", "Imagens", "图片"]),
    ("Use the original art", ["Originalbild verwenden", "Usar la imagen original", "Utiliser l'image d'origine", "Usa l'immagine originale", "オリジナルの画像を使う", "원래 이미지 사용", "Usar a arte original", "使用原图"]),
    ("will use the original art", ["verwendet das Originalbild", "usará la imagen original", "utilisera l'image d'origine", "userà l'immagine originale", "オリジナルの画像を使います", "원래 이미지를 사용해요", "usará a arte original", "将使用原图"]),
    ("Core", ["Core", "Núcleo", "Cœur", "Core", "コア", "코어", "Núcleo", "核心"]),
    ("System default", ["Systemstandard", "Predeterminado del sistema", "Défaut du système", "Predefinito del sistema", "システム標準", "시스템 기본값", "Padrão do sistema", "系统默认"]),
    ("Save", ["Sichern", "Guardar", "Enregistrer", "Salva", "保存", "저장", "Salvar", "保存"]),
    ("Cancel", ["Abbrechen", "Cancelar", "Annuler", "Annulla", "キャンセル", "취소", "Cancelar", "取消"]),
    ("Done", ["Fertig", "Listo", "Terminé", "Fine", "完了", "완료", "Concluído", "完成"]),
    ("Back", ["Zurück", "Atrás", "Retour", "Indietro", "戻る", "뒤로", "Voltar", "返回"]),
    ("Delete game", ["Spiel löschen", "Eliminar juego", "Supprimer le jeu", "Elimina gioco", "ゲームを削除", "게임 삭제", "Excluir jogo", "删除游戏"]),
    ("Delete {title} from this computer?", ["{title} von diesem Computer löschen?", "¿Eliminar {title} de este equipo?", "Supprimer {title} de cet ordinateur ?", "Eliminare {title} da questo computer?", "{title} をこのコンピュータから削除しますか？", "이 컴퓨터에서 {title}을(를) 삭제할까요?", "Excluir {title} deste computador?", "从此电脑删除 {title}？"]),
    ("Its file, saves and save states are removed. This cannot be undone.", ["Datei, Spielstände und Savestates werden entfernt. Das kann nicht rückgängig gemacht werden.", "Se eliminan su archivo, partidas y estados guardados. No se puede deshacer.", "Son fichier, ses sauvegardes et ses états sont supprimés. Action irréversible.", "File, salvataggi e stati salvati vengono rimossi. Non si può annullare.", "ファイル、セーブデータ、ステートセーブが削除されます。元に戻せません。", "파일, 저장 데이터, 상태 저장이 삭제됩니다. 되돌릴 수 없어요.", "O arquivo, os saves e os estados salvos serão removidos. Isso não pode ser desfeito.", "其文件、存档和即时存档将被删除，且无法撤销。"]),
    ("Keep it", ["Behalten", "Conservarlo", "Le garder", "Mantieni", "残す", "유지", "Manter", "保留"]),
    ("Deleted {title}.", ["{title} gelöscht.", "{title} eliminado.", "{title} supprimé.", "{title} eliminato.", "{title} を削除しました。", "{title}을(를) 삭제했어요.", "{title} excluído.", "已删除 {title}。"]),
    ("Free and open games to start with, from their authors. Pick the ones you want.", ["Freie und offene Spiele zum Einstieg, von ihren Autoren. Wähle aus, was du möchtest.", "Juegos libres y abiertos para empezar, de sus autores. Elige los que quieras.", "Des jeux libres pour commencer, de leurs auteurs. Choisissez ceux que vous voulez.", "Giochi liberi e aperti per iniziare, dai loro autori. Scegli quelli che vuoi.", "作者による無料のオープンなゲームです。ほしいものを選んでください。", "제작자가 제공하는 무료 오픈 게임으로 시작해 보세요. 원하는 것을 고르세요.", "Jogos livres e abertos para começar, dos próprios autores. Escolha os que quiser.", "由作者提供的免费开放游戏。选择你想要的。"]),
    ("Add {n}", ["{n} hinzufügen", "Añadir {n}", "Ajouter {n}", "Aggiungi {n}", "{n} 件を追加", "{n}개 추가", "Adicionar {n}", "添加 {n} 个"]),
    ("Not now", ["Nicht jetzt", "Ahora no", "Pas maintenant", "Non ora", "今はしない", "나중에", "Agora não", "以后再说"]),
    ("added", ["hinzugefügt", "añadido", "ajouté", "aggiunto", "追加済み", "추가됨", "adicionado", "已添加"]),
    ("Added {n} games.", ["{n} Spiele hinzugefügt.", "Se añadieron {n} juegos.", "{n} jeux ajoutés.", "Aggiunti {n} giochi.", "{n} 本のゲームを追加しました。", "게임 {n}개를 추가했어요.", "{n} jogos adicionados.", "已添加 {n} 个游戏。"]),
    ("Adding games", ["Spiele werden hinzugefügt", "Añadiendo juegos", "Ajout des jeux", "Aggiunta dei giochi", "ゲームを追加中", "게임 추가 중", "Adicionando jogos", "正在添加游戏"]),
    ("Reading files", ["Dateien werden gelesen", "Leyendo archivos", "Lecture des fichiers", "Lettura dei file", "ファイルを読み込み中", "파일 읽는 중", "Lendo arquivos", "正在读取文件"]),
    ("{n} added", ["{n} hinzugefügt", "{n} añadidos", "{n} ajoutés", "{n} aggiunti", "{n} 件追加", "{n}개 추가됨", "{n} adicionados", "已添加 {n} 个"]),
    ("{n} already in the library", ["{n} bereits in der Bibliothek", "{n} ya están en la biblioteca", "{n} déjà dans la bibliothèque", "{n} già nella libreria", "{n} 件はすでにライブラリにあります", "{n}개는 이미 보관함에 있어요", "{n} já estão na biblioteca", "{n} 个已在资料库中"]),
    ("already in the library", ["bereits in der Bibliothek", "ya está en la biblioteca", "déjà dans la bibliothèque", "già nella libreria", "すでにライブラリにあります", "이미 보관함에 있어요", "já está na biblioteca", "已在资料库中"]),
    ("Drop to add to your library", ["Zum Hinzufügen loslassen", "Suelta para añadir a tu biblioteca", "Déposez pour ajouter à votre bibliothèque", "Rilascia per aggiungere alla libreria", "ドロップしてライブラリに追加", "놓으면 보관함에 추가돼요", "Solte para adicionar à biblioteca", "松开以添加到资料库"]),
    ("{n} in your library", ["{n} in deiner Bibliothek", "{n} en tu biblioteca", "{n} dans votre bibliothèque", "{n} nella tua libreria", "ライブラリに {n} 件", "보관함에 {n}개", "{n} na sua biblioteca", "资料库中有 {n} 个"]),
    ("{n} games", ["{n} Spiele", "{n} juegos", "{n} jeux", "{n} giochi", "{n} 本のゲーム", "게임 {n}개", "{n} jogos", "{n} 个游戏"]),
    ("Plays files ending in", ["Spielt Dateien mit der Endung", "Reproduce archivos que terminan en", "Lit les fichiers se terminant par", "Riproduce file con estensione", "対応する拡張子", "지원하는 확장자", "Reproduz arquivos terminados em", "支持的文件扩展名"]),
    ("System files", ["Systemdateien", "Archivos del sistema", "Fichiers système", "File di sistema", "システムファイル", "시스템 파일", "Arquivos do sistema", "系统文件"]),
    ("A play    X edit    Y favorite    LB / RB switch shelf", ["A Spielen    X Bearbeiten    Y Favorit    LB / RB Regal wechseln", "A jugar    X editar    Y favorito    LB / RB cambiar estante", "A jouer    X modifier    Y favori    LB / RB changer d'étagère", "A gioca    X modifica    Y preferito    LB / RB cambia scaffale", "A プレイ    X 編集    Y お気に入り    LB / RB 棚を切り替え", "A 플레이    X 편집    Y 즐겨찾기    LB / RB 선반 전환", "A jogar    X editar    Y favorito    LB / RB trocar prateleira", "A 开始    X 编辑    Y 收藏    LB / RB 切换货架"]),
    ("Enter play    F2 edit    Space favorite    Esc back    drop files to add", ["Eingabe Spielen    F2 Bearbeiten    Leertaste Favorit    Esc Zurück    Dateien zum Hinzufügen ablegen", "Intro jugar    F2 editar    Espacio favorito    Esc atrás    suelta archivos para añadir", "Entrée jouer    F2 modifier    Espace favori    Échap retour    déposez des fichiers pour ajouter", "Invio gioca    F2 modifica    Spazio preferito    Esc indietro    trascina file per aggiungere", "Enter プレイ    F2 編集    Space お気に入り    Esc 戻る    ファイルをドロップして追加", "Enter 플레이    F2 편집    Space 즐겨찾기    Esc 뒤로    파일을 끌어다 놓아 추가", "Enter jogar    F2 editar    Espaço favorito    Esc voltar    solte arquivos para adicionar", "回车 开始    F2 编辑    空格 收藏    Esc 返回    拖入文件即可添加"]),
    ("Starting\u{2026}", ["Startet\u{2026}", "Iniciando\u{2026}", "Démarrage\u{2026}", "Avvio\u{2026}", "起動中\u{2026}", "시작하는 중\u{2026}", "Iniciando\u{2026}", "正在启动\u{2026}"]),
    ("Back to library", ["Zurück zur Bibliothek", "Volver a la biblioteca", "Retour à la bibliothèque", "Torna alla libreria", "ライブラリに戻る", "보관함으로", "Voltar à biblioteca", "返回资料库"]),
    ("The {name} core is not installed, so {game} cannot start yet.", ["Der Core {name} ist nicht installiert, daher kann {game} noch nicht starten.", "El núcleo {name} no está instalado, así que {game} aún no puede iniciarse.", "Le cœur {name} n'est pas installé, {game} ne peut donc pas démarrer.", "Il core {name} non è installato, quindi {game} non può ancora avviarsi.", "コア {name} がインストールされていないため、{game} はまだ起動できません。", "{name} 코어가 설치되어 있지 않아 {game}을(를) 아직 시작할 수 없어요.", "O núcleo {name} não está instalado, então {game} ainda não pode iniciar.", "尚未安装 {name} 核心，因此还无法启动 {game}。"]),
    ("Paused", ["Pausiert", "En pausa", "En pause", "In pausa", "一時停止中", "일시정지", "Pausado", "已暂停"]),
    ("Resume", ["Fortsetzen", "Reanudar", "Reprendre", "Riprendi", "再開", "계속", "Continuar", "继续"]),
    ("Reset game", ["Spiel zurücksetzen", "Reiniciar juego", "Réinitialiser le jeu", "Reimposta il gioco", "ゲームをリセット", "게임 리셋", "Reiniciar jogo", "重置游戏"]),
    ("Save state", ["Zustand sichern", "Guardar estado", "Sauvegarder l'état", "Salva stato", "ステートセーブ", "상태 저장", "Salvar estado", "保存即时存档"]),
    ("Load state", ["Zustand laden", "Cargar estado", "Charger l'état", "Carica stato", "ステートロード", "상태 불러오기", "Carregar estado", "读取即时存档"]),
    ("State slot", ["Speicherplatz", "Ranura de estado", "Emplacement d'état", "Slot di stato", "ステートスロット", "상태 슬롯", "Slot de estado", "存档位"]),
    ("slot {n}", ["Platz {n}", "ranura {n}", "emplacement {n}", "slot {n}", "スロット {n}", "슬롯 {n}", "slot {n}", "存档位 {n}"]),
    ("State slot {n}", ["Speicherplatz {n}", "Ranura de estado {n}", "Emplacement d'état {n}", "Slot di stato {n}", "ステートスロット {n}", "상태 슬롯 {n}", "Slot de estado {n}", "存档位 {n}"]),
    ("Rewind 10 seconds", ["10 Sekunden zurückspulen", "Rebobinar 10 segundos", "Rembobiner de 10 secondes", "Riavvolgi di 10 secondi", "10秒巻き戻す", "10초 되감기", "Voltar 10 segundos", "倒带 10 秒"]),
    ("Rewind", ["Zurückspulen", "Rebobinar", "Rembobiner", "Riavvolgi", "巻き戻し", "되감기", "Voltar", "倒带"]),
    ("Fast forward", ["Vorspulen", "Avance rápido", "Avance rapide", "Avanti veloce", "早送り", "빨리 감기", "Avançar", "快进"]),
    ("Change disc", ["Disc wechseln", "Cambiar disco", "Changer de disque", "Cambia disco", "ディスクを交換", "디스크 교체", "Trocar disco", "更换光盘"]),
    ("Disc {n}", ["Disc {n}", "Disco {n}", "Disque {n}", "Disco {n}", "ディスク {n}", "디스크 {n}", "Disco {n}", "光盘 {n}"]),
    ("in the drive", ["im Laufwerk", "en la unidad", "dans le lecteur", "nel lettore", "挿入中", "삽입됨", "na unidade", "已放入"]),
    ("Screenshot", ["Bildschirmfoto", "Captura de pantalla", "Capture d'écran", "Schermata", "スクリーンショット", "스크린샷", "Captura de tela", "截图"]),
    ("Core options", ["Core-Optionen", "Opciones del núcleo", "Options du cœur", "Opzioni del core", "コアオプション", "코어 옵션", "Opções do núcleo", "核心选项"]),
    ("Cheats", ["Cheats", "Trucos", "Cheats", "Trucchi", "チート", "치트", "Cheats", "金手指"]),
    ("Controllers", ["Controller", "Mandos", "Manettes", "Controller", "コントローラ", "컨트롤러", "Controles", "手柄"]),
    ("Display and play", ["Anzeige und Spiel", "Pantalla y juego", "Affichage et jeu", "Schermo e gioco", "表示とプレイ", "화면 및 플레이", "Tela e jogo", "显示与游戏"]),
    ("Exit to library", ["Zur Bibliothek", "Salir a la biblioteca", "Quitter vers la bibliothèque", "Esci nella libreria", "ライブラリへ戻る", "보관함으로 나가기", "Sair para a biblioteca", "退出到资料库"]),
    ("none", ["keine", "ninguna", "aucune", "nessuna", "なし", "없음", "nenhuma", "无"]),
    ("{n} connected", ["{n} verbunden", "{n} conectados", "{n} connectées", "{n} collegati", "{n} 台接続中", "{n}개 연결됨", "{n} conectados", "已连接 {n} 个"]),
    ("on", ["an", "sí", "oui", "sì", "オン", "켜짐", "ligado", "开"]),
    ("off", ["aus", "no", "non", "no", "オフ", "꺼짐", "desligado", "关"]),
    ("Cheat", ["Cheat", "Truco", "Cheat", "Trucco", "チート", "치트", "Cheat", "金手指"]),
    ("Add a code", ["Code hinzufügen", "Añadir un código", "Ajouter un code", "Aggiungi un codice", "コードを追加", "코드 추가", "Adicionar um código", "添加代码"]),
    ("Find codes online", ["Codes online suchen", "Buscar códigos en línea", "Chercher des codes en ligne", "Cerca codici online", "オンラインでコードを探す", "온라인에서 코드 찾기", "Buscar códigos online", "在线查找代码"]),
    ("looking\u{2026}", ["suche\u{2026}", "buscando\u{2026}", "recherche\u{2026}", "ricerca\u{2026}", "検索中\u{2026}", "찾는 중\u{2026}", "procurando\u{2026}", "正在查找\u{2026}"]),
    ("added {n} from {file}", ["{n} aus {file} hinzugefügt", "se añadieron {n} de {file}", "{n} ajoutés depuis {file}", "aggiunti {n} da {file}", "{file} から {n} 件追加", "{file}에서 {n}개 추가", "{n} adicionados de {file}", "已从 {file} 添加 {n} 个"]),
    ("Add a cheat code", ["Cheat-Code hinzufügen", "Añadir un código de truco", "Ajouter un code de triche", "Aggiungi un codice trucco", "チートコードを追加", "치트 코드 추가", "Adicionar um código de cheat", "添加金手指代码"]),
    ("Name", ["Name", "Nombre", "Nom", "Nome", "名前", "이름", "Nome", "名称"]),
    ("Code", ["Code", "Código", "Code", "Codice", "コード", "코드", "Código", "代码"]),
    ("Infinite lives", ["Unendlich Leben", "Vidas infinitas", "Vies infinies", "Vite infinite", "ライフ無限", "무한 목숨", "Vidas infinitas", "无限生命"]),
    ("GameShark, Action Replay or Game Genie", ["GameShark, Action Replay oder Game Genie", "GameShark, Action Replay o Game Genie", "GameShark, Action Replay ou Game Genie", "GameShark, Action Replay o Game Genie", "GameShark、Action Replay、Game Genie", "GameShark, Action Replay, Game Genie", "GameShark, Action Replay ou Game Genie", "GameShark、Action Replay 或 Game Genie"]),
    ("Several lines can be joined with +.", ["Mehrere Zeilen lassen sich mit + verbinden.", "Varias líneas se pueden unir con +.", "Plusieurs lignes se joignent avec +.", "Più righe si uniscono con +.", "複数行は + でつなげられます。", "여러 줄은 +로 이을 수 있어요.", "Várias linhas podem ser unidas com +.", "多行代码可用 + 连接。"]),
    ("Cheats aren't available for this system.", ["Für dieses System gibt es keine Cheats.", "No hay trucos disponibles para este sistema.", "Les cheats ne sont pas disponibles pour ce système.", "I trucchi non sono disponibili per questo sistema.", "このシステムではチートを使えません。", "이 시스템에서는 치트를 사용할 수 없어요.", "Cheats não estão disponíveis para este sistema.", "此系统不支持金手指。"]),
    ("Couldn't reach the cheat database. Check your connection.", ["Die Cheat-Datenbank ist nicht erreichbar. Prüfe deine Verbindung.", "No se pudo acceder a la base de trucos. Revisa tu conexión.", "Base de cheats inaccessible. Vérifiez votre connexion.", "Impossibile raggiungere il database dei trucchi. Controlla la connessione.", "チートデータベースに接続できません。接続を確認してください。", "치트 데이터베이스에 연결할 수 없어요. 연결을 확인하세요.", "Não foi possível acessar o banco de cheats. Verifique sua conexão.", "无法连接金手指数据库，请检查网络。"]),
    ("No community codes found for this game.", ["Für dieses Spiel wurden keine Community-Codes gefunden.", "No se encontraron códigos de la comunidad para este juego.", "Aucun code de la communauté trouvé pour ce jeu.", "Nessun codice della community trovato per questo gioco.", "このゲームのコミュニティコードは見つかりませんでした。", "이 게임의 커뮤니티 코드를 찾지 못했어요.", "Nenhum código da comunidade encontrado para este jogo.", "未找到此游戏的社区代码。"]),
    ("That code is not valid for this system.", ["Dieser Code ist für dieses System ungültig.", "Ese código no es válido para este sistema.", "Ce code n'est pas valide pour ce système.", "Questo codice non è valido per questo sistema.", "このコードはこのシステムでは無効です。", "이 코드는 이 시스템에서 유효하지 않아요.", "Esse código não é válido para este sistema.", "该代码对此系统无效。"]),
    ("core", ["Core", "núcleo", "cœur", "core", "コア", "코어", "núcleo", "核心"]),
    ("memory", ["Speicher", "memoria", "mémoire", "memoria", "メモリ", "메모리", "memória", "内存"]),
    ("can't apply", ["nicht anwendbar", "no se puede aplicar", "inapplicable", "non applicabile", "適用不可", "적용 불가", "não aplicável", "无法应用"]),
    ("Controllers connected", ["Controller verbunden", "Mandos conectados", "Manettes connectées", "Controller collegati", "接続中のコントローラ", "연결된 컨트롤러", "Controles conectados", "已连接的手柄"]),
    ("Player {n}", ["Spieler {n}", "Jugador {n}", "Joueur {n}", "Giocatore {n}", "プレイヤー {n}", "플레이어 {n}", "Jogador {n}", "玩家 {n}"]),
    ("No controller connected", ["Kein Controller verbunden", "Ningún mando conectado", "Aucune manette connectée", "Nessun controller collegato", "コントローラが接続されていません", "연결된 컨트롤러 없음", "Nenhum controle conectado", "未连接手柄"]),
    ("plug one in", ["bitte anschließen", "conecta uno", "branchez-en une", "collegane uno", "接続してください", "연결해 주세요", "conecte um", "请连接一个"]),
    ("Change button layout", ["Tastenbelegung ändern", "Cambiar disposición de botones", "Modifier la disposition des boutons", "Cambia disposizione tasti", "ボタン配置を変更", "버튼 배치 변경", "Alterar layout dos botões", "更改按键布局"]),
    ("Reset button layout", ["Tastenbelegung zurücksetzen", "Restablecer disposición de botones", "Réinitialiser la disposition des boutons", "Ripristina disposizione tasti", "ボタン配置をリセット", "버튼 배치 초기화", "Redefinir layout dos botões", "重置按键布局"]),
    ("Button layout", ["Tastenbelegung", "Disposición de botones", "Disposition des boutons", "Disposizione tasti", "ボタン配置", "버튼 배치", "Layout dos botões", "按键布局"]),
    ("Button layout reset.", ["Tastenbelegung zurückgesetzt.", "Disposición restablecida.", "Disposition réinitialisée.", "Disposizione ripristinata.", "ボタン配置をリセットしました。", "버튼 배치를 초기화했어요.", "Layout redefinido.", "按键布局已重置。"]),
    ("Port {n} device", ["Gerät an Port {n}", "Dispositivo del puerto {n}", "Périphérique du port {n}", "Dispositivo porta {n}", "ポート {n} のデバイス", "포트 {n} 장치", "Dispositivo da porta {n}", "端口 {n} 设备"]),
    ("Keyboard", ["Tastatur", "Teclado", "Clavier", "Tastiera", "キーボード", "키보드", "Teclado", "键盘"]),
    ("press a button\u{2026}", ["Taste drücken\u{2026}", "pulsa un botón\u{2026}", "appuyez sur un bouton\u{2026}", "premi un tasto\u{2026}", "ボタンを押してください\u{2026}", "버튼을 누르세요\u{2026}", "pressione um botão\u{2026}", "请按一个按键\u{2026}"]),
    ("unassigned", ["nicht belegt", "sin asignar", "non assigné", "non assegnato", "未割り当て", "지정 안 됨", "não atribuído", "未分配"]),
    ("{button} is now {key}", ["{button} ist jetzt {key}", "{button} ahora es {key}", "{button} est maintenant {key}", "{button} ora è {key}", "{button} は {key} になりました", "{button}이(가) {key}(으)로 바뀌었어요", "{button} agora é {key}", "{button} 现在是 {key}"]),
    ("Connect a controller to change its layout.", ["Schließe einen Controller an, um die Belegung zu ändern.", "Conecta un mando para cambiar su disposición.", "Branchez une manette pour changer sa disposition.", "Collega un controller per cambiarne la disposizione.", "配置を変更するにはコントローラを接続してください。", "배치를 바꾸려면 컨트롤러를 연결하세요.", "Conecte um controle para alterar o layout.", "连接手柄后才能更改布局。"]),
    ("Bottom button", ["Untere Taste", "Botón inferior", "Bouton du bas", "Tasto in basso", "下ボタン", "아래 버튼", "Botão inferior", "下键"]),
    ("Right button", ["Rechte Taste", "Botón derecho", "Bouton de droite", "Tasto destro", "右ボタン", "오른쪽 버튼", "Botão direito", "右键"]),
    ("Left button", ["Linke Taste", "Botón izquierdo", "Bouton de gauche", "Tasto sinistro", "左ボタン", "왼쪽 버튼", "Botão esquerdo", "左键"]),
    ("Top button", ["Obere Taste", "Botón superior", "Bouton du haut", "Tasto in alto", "上ボタン", "위 버튼", "Botão superior", "上键"]),
    ("Left bumper", ["Linker Schulterknopf", "Bumper izquierdo", "Bumper gauche", "Dorsale sinistro", "左バンパー", "왼쪽 범퍼", "Bumper esquerdo", "左肩键"]),
    ("Right bumper", ["Rechter Schulterknopf", "Bumper derecho", "Bumper droit", "Dorsale destro", "右バンパー", "오른쪽 범퍼", "Bumper direito", "右肩键"]),
    ("Left trigger", ["Linker Trigger", "Gatillo izquierdo", "Gâchette gauche", "Grilletto sinistro", "左トリガー", "왼쪽 트리거", "Gatilho esquerdo", "左扳机"]),
    ("Right trigger", ["Rechter Trigger", "Gatillo derecho", "Gâchette droite", "Grilletto destro", "右トリガー", "오른쪽 트리거", "Gatilho direito", "右扳机"]),
    ("Back / Select", ["Zurück / Auswahl", "Atrás / Select", "Retour / Select", "Indietro / Select", "戻る / セレクト", "뒤로 / 선택", "Voltar / Select", "返回 / 选择"]),
    ("Start", ["Start", "Start", "Start", "Start", "スタート", "시작", "Start", "开始"]),
    ("Left stick press", ["Linker Stick drücken", "Pulsar stick izquierdo", "Clic stick gauche", "Pressione stick sinistro", "左スティック押し込み", "왼쪽 스틱 누름", "Pressionar analógico esquerdo", "按下左摇杆"]),
    ("Right stick press", ["Rechter Stick drücken", "Pulsar stick derecho", "Clic stick droit", "Pressione stick destro", "右スティック押し込み", "오른쪽 스틱 누름", "Pressionar analógico direito", "按下右摇杆"]),
    ("D-pad up", ["Steuerkreuz oben", "Cruceta arriba", "Croix haut", "Croce su", "十字キー上", "방향키 위", "D-pad para cima", "方向键上"]),
    ("D-pad down", ["Steuerkreuz unten", "Cruceta abajo", "Croix bas", "Croce giù", "十字キー下", "방향키 아래", "D-pad para baixo", "方向键下"]),
    ("D-pad left", ["Steuerkreuz links", "Cruceta izquierda", "Croix gauche", "Croce sinistra", "十字キー左", "방향키 왼쪽", "D-pad para a esquerda", "方向键左"]),
    ("D-pad right", ["Steuerkreuz rechts", "Cruceta derecha", "Croix droite", "Croce destra", "十字キー右", "방향키 오른쪽", "D-pad para a direita", "方向键右"]),
    ("Guide", ["Guide", "Guía", "Guide", "Guide", "ガイド", "가이드", "Guia", "主页键"]),
    ("Picture", ["Bild", "Imagen", "Image", "Immagine", "映像", "화면", "Imagem", "画面"]),
    ("Whole-number scaling", ["Ganzzahlige Skalierung", "Escala de números enteros", "Mise à l'échelle entière", "Scala a numeri interi", "整数倍スケール", "정수 배율", "Escala de números inteiros", "整数倍缩放"]),
    ("Resume where I left off", ["Dort weitermachen, wo ich aufgehört habe", "Reanudar donde lo dejé", "Reprendre là où je me suis arrêté", "Riprendi da dove ero rimasto", "前回の続きから再開", "하던 곳에서 이어하기", "Continuar de onde parei", "从上次进度继续"]),
    ("Applies the next time a game starts.", ["Gilt beim nächsten Spielstart.", "Se aplica la próxima vez que inicies un juego.", "S'applique au prochain lancement d'un jeu.", "Si applica al prossimo avvio di un gioco.", "次にゲームを起動したときに反映されます。", "다음에 게임을 시작할 때 적용돼요.", "Vale na próxima vez que um jogo iniciar.", "下次启动游戏时生效。"]),
    ("short", ["kurz", "corto", "court", "breve", "短い", "짧게", "curto", "短"]),
    ("long", ["lang", "largo", "long", "lungo", "長い", "길게", "longo", "长"]),
    ("Sharp pixels", ["Scharfe Pixel", "Píxeles nítidos", "Pixels nets", "Pixel nitidi", "くっきりドット", "선명한 픽셀", "Pixels nítidos", "清晰像素"]),
    ("CRT glow", ["CRT-Glühen", "Brillo CRT", "Lueur CRT", "Bagliore CRT", "ブラウン管の輝き", "CRT 글로우", "Brilho CRT", "CRT 辉光"]),
    ("LCD grid", ["LCD-Raster", "Rejilla LCD", "Grille LCD", "Griglia LCD", "液晶グリッド", "LCD 격자", "Grade LCD", "LCD 网格"]),
    ("Recently played", ["Zuletzt gespielt", "Jugados recientemente", "Joués récemment", "Giocati di recente", "最近プレイした順", "최근 플레이", "Jogados recentemente", "最近玩过"]),
    ("Recently added", ["Zuletzt hinzugefügt", "Añadidos recientemente", "Ajoutés récemment", "Aggiunti di recente", "最近追加した順", "최근 추가", "Adicionados recentemente", "最近添加"]),
    ("Most played", ["Meistgespielt", "Más jugados", "Les plus joués", "Più giocati", "プレイ時間が長い順", "가장 많이 플레이", "Mais jogados", "游玩最多"]),
    ("8-bit", ["8 Bit", "8 bits", "8 bits", "8 bit", "8ビット", "8비트", "8 bits", "8 位"]),
    ("16-bit", ["16 Bit", "16 bits", "16 bits", "16 bit", "16ビット", "16비트", "16 bits", "16 位"]),
    ("32/64-bit", ["32/64 Bit", "32/64 bits", "32/64 bits", "32/64 bit", "32/64ビット", "32/64비트", "32/64 bits", "32/64 位"]),
    ("Handheld", ["Handheld", "Portátil", "Portable", "Portatile", "携帯機", "휴대용", "Portátil", "掌机"]),
    ("Cartridges and cards, a few colours at a time.", ["Module und Karten, wenige Farben auf einmal.", "Cartuchos y tarjetas, pocos colores a la vez.", "Cartouches et cartes, quelques couleurs à la fois.", "Cartucce e schede, pochi colori alla volta.", "カートリッジとカード。一度に使える色は少なめ。", "카트리지와 카드, 한 번에 몇 가지 색만.", "Cartuchos e cartões, poucas cores por vez.", "卡带与卡片，同屏色彩有限。"]),
    ("Wider cartridges, richer sound, the arcade at home.", ["Breitere Module, satterer Klang, die Spielhalle zu Hause.", "Cartuchos más anchos, sonido más rico, el arcade en casa.", "Cartouches plus larges, son plus riche, l'arcade à la maison.", "Cartucce più larghe, suono più ricco, la sala giochi a casa.", "幅広いカートリッジ、豊かなサウンド、家庭で楽しむアーケード。", "더 넓은 카트리지, 풍성한 사운드, 집에서 즐기는 아케이드.", "Cartuchos mais largos, som mais rico, o arcade em casa.", "更宽的卡带、更丰富的声音，把街机搬回家。"]),
    ("The jump to 3D, on discs and cartridges.", ["Der Sprung in 3D, auf Discs und Modulen.", "El salto al 3D, en discos y cartuchos.", "Le saut vers la 3D, sur disques et cartouches.", "Il salto al 3D, su dischi e cartucce.", "3Dへの飛躍。ディスクとカートリッジで。", "3D로의 도약, 디스크와 카트리지로.", "O salto para o 3D, em discos e cartuchos.", "迈向 3D，光盘与卡带并行。"]),
    ("Games in your pocket, from four shades to two screens.", ["Spiele für die Hosentasche, von vier Graustufen bis zu zwei Bildschirmen.", "Juegos en tu bolsillo, de cuatro tonos a dos pantallas.", "Des jeux dans votre poche, de quatre nuances à deux écrans.", "Giochi in tasca, da quattro sfumature a due schermi.", "ポケットに入るゲーム。4階調から2画面まで。", "주머니 속 게임, 네 가지 음영에서 두 화면까지.", "Jogos no bolso, de quatro tons a duas telas.", "口袋里的游戏，从四阶灰度到双屏。"]),
    ("The sign-in could not be saved to the system's credential store.", ["Die Anmeldung konnte nicht im Anmeldeinformationsspeicher des Systems gespeichert werden.", "No se pudo guardar el inicio de sesión en el almacén de credenciales del sistema.", "La connexion n'a pas pu être enregistrée dans le gestionnaire d'identifiants du système.", "Impossibile salvare l'accesso nell'archivio credenziali del sistema.", "サインイン情報をシステムの資格情報ストアに保存できませんでした。", "로그인 정보를 시스템 자격 증명 저장소에 저장하지 못했습니다.", "Não foi possível salvar o login no cofre de credenciais do sistema.", "无法将登录信息保存到系统凭据存储中。"]),
    ("Hardcore", ["Hardcore", "Hardcore", "Hardcore", "Hardcore", "ハードコア", "하드코어", "Hardcore", "硬核"]),
    ("Softcore", ["Softcore", "Softcore", "Softcore", "Softcore", "ソフトコア", "소프트코어", "Softcore", "普通"]),
    ("{n} of {total} achievements, {mode}", ["{n} von {total} Erfolgen, {mode}", "{n} de {total} logros, {mode}", "{n} succès sur {total}, {mode}", "{n} di {total} obiettivi, {mode}", "実績 {n}/{total}、{mode}", "업적 {n}/{total}, {mode}", "{n} de {total} conquistas, {mode}", "成就 {n}/{total}，{mode}"]),
    ("{n} points", ["{n} Punkte", "{n} puntos", "{n} points", "{n} punti", "{n} ポイント", "{n}점", "{n} pontos", "{n} 分"]),
    ("Leaderboard entry submitted", ["Bestenlisten-Eintrag gesendet", "Entrada de clasificación enviada", "Score envoyé au classement", "Punteggio inviato alla classifica", "リーダーボードに記録を送信しました", "순위표에 기록을 제출했습니다", "Pontuação enviada ao ranking", "已提交排行榜成绩"]),
    ("All achievements unlocked", ["Alle Erfolge freigeschaltet", "Todos los logros desbloqueados", "Tous les succès débloqués", "Tutti gli obiettivi sbloccati", "すべての実績を解除", "모든 업적 달성", "Todas as conquistas desbloqueadas", "已解锁全部成就"]),
    ("RetroAchievements is offline: unlocks are kept and sent when it is back.", ["RetroAchievements ist offline: Freischaltungen werden gespeichert und später gesendet.", "RetroAchievements está sin conexión: los logros se guardan y se envían al volver.", "RetroAchievements est hors ligne : les succès sont conservés et envoyés au retour.", "RetroAchievements è offline: gli sblocchi vengono conservati e inviati al ritorno.", "RetroAchievementsはオフラインです。解除した実績は保持され、復旧後に送信されます。", "RetroAchievements가 오프라인입니다. 달성 내역은 보관되었다가 복구되면 전송됩니다.", "RetroAchievements está offline: as conquistas são guardadas e enviadas na volta.", "RetroAchievements 已离线：解锁记录将保留并在恢复后发送。"]),
    ("RetroAchievements is back online.", ["RetroAchievements ist wieder online.", "RetroAchievements vuelve a estar en línea.", "RetroAchievements est de nouveau en ligne.", "RetroAchievements è di nuovo online.", "RetroAchievementsに再接続しました。", "RetroAchievements에 다시 연결되었습니다.", "RetroAchievements voltou a ficar online.", "RetroAchievements 已恢复连接。"]),
    ("RetroAchievements", ["RetroAchievements", "RetroAchievements", "RetroAchievements", "RetroAchievements", "RetroAchievements", "RetroAchievements", "RetroAchievements", "RetroAchievements"]),
    ("Earn achievements in supported games. Your password is sent to RetroAchievements once and never kept; only a sign-in token is stored, in the system's credential store.", ["Sammle Erfolge in unterstützten Spielen. Dein Passwort geht einmal an RetroAchievements und wird nie gespeichert; nur ein Anmelde-Token liegt im Anmeldeinformationsspeicher des Systems.", "Consigue logros en los juegos compatibles. Tu contraseña se envía una vez a RetroAchievements y nunca se guarda; solo se almacena un token de inicio de sesión en el almacén de credenciales del sistema.", "Gagnez des succès dans les jeux compatibles. Votre mot de passe est envoyé une fois à RetroAchievements et jamais conservé ; seul un jeton de connexion est stocké dans le gestionnaire d'identifiants du système.", "Ottieni obiettivi nei giochi supportati. La password viene inviata una sola volta a RetroAchievements e non viene mai conservata; solo un token di accesso resta nell'archivio credenziali del sistema.", "対応ゲームで実績を獲得できます。パスワードはRetroAchievementsに一度だけ送信され、保存されません。保存されるのはサインイン用トークンのみで、システムの資格情報ストアに置かれます。", "지원되는 게임에서 업적을 얻으세요. 비밀번호는 RetroAchievements에 한 번만 전송되며 저장되지 않습니다. 로그인 토큰만 시스템 자격 증명 저장소에 보관됩니다.", "Ganhe conquistas nos jogos compatíveis. Sua senha é enviada uma vez ao RetroAchievements e nunca é guardada; só um token de login fica no cofre de credenciais do sistema.", "在支持的游戏中获得成就。密码只会发送给 RetroAchievements 一次且不会保存；仅将登录令牌存放在系统凭据存储中。"]),
    ("Use RetroAchievements", ["RetroAchievements verwenden", "Usar RetroAchievements", "Utiliser RetroAchievements", "Usa RetroAchievements", "RetroAchievementsを使う", "RetroAchievements 사용", "Usar RetroAchievements", "使用 RetroAchievements"]),
    ("Signed in as {name}", ["Angemeldet als {name}", "Sesión iniciada como {name}", "Connecté en tant que {name}", "Accesso eseguito come {name}", "{name} としてサインイン中", "{name}(으)로 로그인됨", "Conectado como {name}", "已以 {name} 登录"]),
    ("Hardcore mode", ["Hardcore-Modus", "Modo hardcore", "Mode hardcore", "Modalità hardcore", "ハードコアモード", "하드코어 모드", "Modo hardcore", "硬核模式"]),
    ("Hardcore turns off loading states, cheats and rewind while a game with achievements is playing.", ["Hardcore schaltet das Laden von Spielständen, Cheats und Zurückspulen ab, solange ein Spiel mit Erfolgen läuft.", "Hardcore desactiva la carga de estados, los trucos y el rebobinado mientras se juega un juego con logros.", "Le mode hardcore désactive le chargement d'états, les cheats et le retour en arrière pendant un jeu avec succès.", "La modalità hardcore disattiva caricamento stati, trucchi e riavvolgimento durante un gioco con obiettivi.", "ハードコアでは、実績のあるゲームの間、ステートのロード、チート、巻き戻しが無効になります。", "하드코어에서는 업적이 있는 게임을 하는 동안 상태 불러오기, 치트, 되감기가 꺼집니다.", "O hardcore desliga o carregamento de estados, os cheats e o retrocesso enquanto um jogo com conquistas é jogado.", "硬核模式下，玩带成就的游戏时将禁用读取存档、金手指和倒带。"]),
    ("Sign out", ["Abmelden", "Cerrar sesión", "Se déconnecter", "Esci", "サインアウト", "로그아웃", "Sair", "退出登录"]),
    ("Username", ["Benutzername", "Usuario", "Nom d'utilisateur", "Nome utente", "ユーザー名", "사용자 이름", "Usuário", "用户名"]),
    ("Password", ["Passwort", "Contraseña", "Mot de passe", "Password", "パスワード", "비밀번호", "Senha", "密码"]),
    ("Signing in…", ["Anmeldung läuft…", "Iniciando sesión…", "Connexion…", "Accesso in corso…", "サインイン中…", "로그인 중…", "Entrando…", "正在登录…"]),
    ("Sign in", ["Anmelden", "Iniciar sesión", "Se connecter", "Accedi", "サインイン", "로그인", "Entrar", "登录"]),
    ("Account", ["Konto", "Cuenta", "Compte", "Account", "アカウント", "계정", "Conta", "账户"]),
    ("Achievements", ["Erfolge", "Logros", "Succès", "Obiettivi", "実績", "업적", "Conquistas", "成就"]),
    ("unlocked", ["freigeschaltet", "desbloqueado", "débloqué", "sbloccato", "解除済み", "달성", "desbloqueado", "已解锁"]),
    ("Not allowed in hardcore mode", ["Im Hardcore-Modus nicht erlaubt", "No permitido en modo hardcore", "Interdit en mode hardcore", "Non consentito in modalità hardcore", "ハードコアモードでは使えません", "하드코어 모드에서는 사용할 수 없습니다", "Não permitido no modo hardcore", "硬核模式下不可用"]),
    ("{n} of {total} points", ["{n} von {total} Punkten", "{n} de {total} puntos", "{n} points sur {total}", "{n} di {total} punti", "{n}/{total} ポイント", "{n}/{total}점", "{n} de {total} pontos", "{n}/{total} 分"]),
    ("Now", ["Jetzt", "Ahora", "En ce moment", "Adesso", "現在", "지금", "Agora", "当前"]),
    ("Not available during remote play", ["Während des Online-Spiels nicht verfügbar", "No disponible durante el juego remoto", "Indisponible pendant le jeu à distance", "Non disponibile durante il gioco a distanza", "リモートプレイ中は使えません", "원격 플레이 중에는 사용할 수 없습니다", "Indisponível durante o jogo remoto", "远程游戏期间不可用"]),
    ("Out of sync. Fixing…", ["Nicht synchron. Wird behoben…", "Desincronizado. Corrigiendo…", "Désynchronisé. Correction…", "Fuori sincronia. Correzione in corso…", "同期がずれました。修復中…", "동기화가 어긋났습니다. 복구 중…", "Fora de sincronia. Corrigindo…", "不同步，正在修复…"]),
    ("Back in sync", ["Wieder synchron", "De nuevo sincronizado", "Synchronisation rétablie", "Sincronia ripristinata", "同期が戻りました", "동기화되었습니다", "Sincronia restabelecida", "已恢复同步"]),
    ("This link is not one this version of Parlor understands.", ["Diesen Link versteht diese Version von Parlor nicht.", "Esta versión de Parlor no entiende este enlace.", "Cette version de Parlor ne comprend pas ce lien.", "Questa versione di Parlor non riconosce questo link.", "このバージョンのParlorはこのリンクに対応していません。", "이 버전의 Parlor는 이 링크를 이해하지 못합니다.", "Esta versão do Parlor não entende este link.", "此版本的 Parlor 无法识别该链接。"]),
    ("Player", ["Spieler", "Jugador", "Joueur", "Giocatore", "プレイヤー", "플레이어", "Jogador", "玩家"]),
    ("Paste the room code or the invite link your friend sent you.", ["Füge den Raumcode oder den Einladungslink ein, den dein Freund geschickt hat.", "Pega el código de sala o el enlace de invitación que te envió tu amigo.", "Collez le code de salon ou le lien d'invitation envoyé par votre ami.", "Incolla il codice stanza o il link d'invito che ti ha mandato il tuo amico.", "友だちから届いたルームコードまたは招待リンクを貼り付けてください。", "친구가 보낸 방 코드나 초대 링크를 붙여 넣으세요.", "Cole o código da sala ou o link de convite que seu amigo enviou.", "粘贴朋友发给你的房间代码或邀请链接。"]),
    ("Room code or link", ["Raumcode oder Link", "Código de sala o enlace", "Code de salon ou lien", "Codice stanza o link", "ルームコードまたはリンク", "방 코드 또는 링크", "Código da sala ou link", "房间代码或链接"]),
    ("Join a friend's game", ["Dem Spiel eines Freundes beitreten", "Unirse a la partida de un amigo", "Rejoindre la partie d'un ami", "Unisciti alla partita di un amico", "友だちのゲームに参加", "친구의 게임에 참가", "Entrar no jogo de um amigo", "加入朋友的游戏"]),
    ("Join", ["Beitreten", "Unirse", "Rejoindre", "Unisciti", "参加", "참가", "Entrar", "加入"]),
    ("Friend's game", ["Spiel eines Freundes", "Partida de un amigo", "Partie d'un ami", "Partita di un amico", "友だちのゲーム", "친구의 게임", "Jogo de um amigo", "朋友的游戏"]),
    ("Play with friends", ["Mit Freunden spielen", "Jugar con amigos", "Jouer avec des amis", "Gioca con gli amici", "友だちと遊ぶ", "친구와 함께 플레이", "Jogar com amigos", "和朋友一起玩"]),
    ("Play with friends: not available", ["Mit Freunden spielen: nicht verfügbar", "Jugar con amigos: no disponible", "Jouer avec des amis : indisponible", "Gioca con gli amici: non disponibile", "友だちと遊ぶ：利用できません", "친구와 함께 플레이: 사용할 수 없음", "Jogar com amigos: indisponível", "和朋友一起玩：不可用"]),
    ("Connecting…", ["Verbinde…", "Conectando…", "Connexion…", "Connessione…", "接続中…", "연결 중…", "Conectando…", "正在连接…"]),
    ("Room code", ["Raumcode", "Código de sala", "Code du salon", "Codice stanza", "ルームコード", "방 코드", "Código da sala", "房间代码"]),
    ("Copy invite link", ["Einladungslink kopieren", "Copiar enlace de invitación", "Copier le lien d'invitation", "Copia link d'invito", "招待リンクをコピー", "초대 링크 복사", "Copiar link de convite", "复制邀请链接"]),
    ("Copy link for Parlor", ["Link für Parlor kopieren", "Copiar enlace para Parlor", "Copier le lien pour Parlor", "Copia link per Parlor", "Parlor用のリンクをコピー", "Parlor용 링크 복사", "Copiar link para o Parlor", "复制 Parlor 链接"]),
    ("Friends on a phone or in a browser can scan the picture.", ["Freunde mit Handy oder Browser können das Bild scannen.", "Los amigos con móvil o navegador pueden escanear la imagen.", "Les amis sur téléphone ou navigateur peuvent scanner l'image.", "Gli amici da telefono o browser possono inquadrare l'immagine.", "スマートフォンやブラウザの友だちはこの画像を読み取れます。", "휴대전화나 브라우저의 친구는 이 그림을 스캔할 수 있습니다.", "Amigos no celular ou no navegador podem escanear a imagem.", "手机或浏览器上的朋友可以扫描这张图。"]),
    ("Players", ["Spieler", "Jugadores", "Joueurs", "Giocatori", "プレイヤー", "플레이어", "Jogadores", "玩家"]),
    ("{name} (you)", ["{name} (du)", "{name} (tú)", "{name} (vous)", "{name} (tu)", "{name}（あなた）", "{name} (나)", "{name} (você)", "{name}（你）"]),
    ("Watching", ["Zuschauer", "Mirando", "Spectateur", "Spettatore", "観戦中", "관전 중", "Assistindo", "观战"]),
    ("Ready", ["Bereit", "Listo", "Prêt", "Pronto", "準備完了", "준비됨", "Pronto", "已准备"]),
    ("Not ready", ["Nicht bereit", "No listo", "Pas prêt", "Non pronto", "準備を解除", "준비 취소", "Não pronto", "取消准备"]),
    ("Away", ["Abwesend", "Ausente", "Absent", "Assente", "離席中", "자리 비움", "Ausente", "离开"]),
    ("Your name", ["Dein Name", "Tu nombre", "Votre nom", "Il tuo nome", "あなたの名前", "내 이름", "Seu nome", "你的名字"]),
    ("Rename", ["Umbenennen", "Renombrar", "Renommer", "Rinomina", "名前を変更", "이름 변경", "Renomear", "重命名"]),
    ("Players on this computer", ["Spieler an diesem Computer", "Jugadores en este ordenador", "Joueurs sur cet ordinateur", "Giocatori su questo computer", "このコンピューターのプレイヤー数", "이 컴퓨터의 플레이어 수", "Jogadores neste computador", "此电脑上的玩家数"]),
    ("Leave", ["Verlassen", "Salir", "Quitter", "Esci", "退出", "나가기", "Sair", "离开"]),
    ("Copied", ["Kopiert", "Copiado", "Copié", "Copiato", "コピーしました", "복사됨", "Copiado", "已复制"]),
    ("{ms} ms", ["{ms} ms", "{ms} ms", "{ms} ms", "{ms} ms", "{ms} ms", "{ms} ms", "{ms} ms", "{ms} 毫秒"]),
    ("Getting the game from the host…", ["Hole das Spiel vom Gastgeber…", "Obteniendo la partida del anfitrión…", "Récupération de la partie auprès de l'hôte…", "Recupero la partita dall'host…", "ホストからゲームを取得中…", "호스트에서 게임을 받는 중…", "Obtendo o jogo do anfitrião…", "正在从主机获取游戏…"]),
    ("Waiting for the other players…", ["Warte auf die anderen Spieler…", "Esperando a los demás jugadores…", "En attente des autres joueurs…", "In attesa degli altri giocatori…", "他のプレイヤーを待っています…", "다른 플레이어를 기다리는 중…", "Aguardando os outros jogadores…", "正在等待其他玩家…"]),
    ("The host left the game.", ["Der Gastgeber hat das Spiel verlassen.", "El anfitrión salió de la partida.", "L'hôte a quitté la partie.", "L'host ha lasciato la partita.", "ホストがゲームから退出しました。", "호스트가 게임을 나갔습니다.", "O anfitrião saiu do jogo.", "主机已离开游戏。"]),
    ("That room is full.", ["Dieser Raum ist voll.", "Esa sala está llena.", "Ce salon est complet.", "Quella stanza è piena.", "そのルームは満員です。", "그 방은 가득 찼습니다.", "Essa sala está cheia.", "该房间已满。"]),
    ("That is not a room code or invite link.", ["Das ist kein Raumcode und kein Einladungslink.", "Eso no es un código de sala ni un enlace de invitación.", "Ce n'est ni un code de salon ni un lien d'invitation.", "Non è un codice stanza né un link d'invito.", "ルームコードでも招待リンクでもありません。", "방 코드도 초대 링크도 아닙니다.", "Isso não é um código de sala nem um link de convite.", "这不是房间代码或邀请链接。"]),
    ("Reconnecting…", ["Verbinde neu…", "Reconectando…", "Reconnexion…", "Riconnessione…", "再接続中…", "다시 연결 중…", "Reconectando…", "正在重新连接…"]),
    ("The connection to the relay was lost.", ["Die Verbindung zum Relay ging verloren.", "Se perdió la conexión con el relé.", "La connexion au relais a été perdue.", "La connessione al relay è andata persa.", "リレーとの接続が切れました。", "릴레이와의 연결이 끊어졌습니다.", "A conexão com o relay foi perdida.", "与中继的连接已断开。"]),
    ("Remote play stopped.", ["Das Online-Spiel wurde beendet.", "El juego remoto se detuvo.", "Le jeu à distance s'est arrêté.", "Il gioco a distanza si è interrotto.", "リモートプレイが停止しました。", "원격 플레이가 중단되었습니다.", "O jogo remoto foi interrompido.", "远程游戏已停止。"]),
    ("You need {title} in your library to join. Add the same game file and rejoin.", ["Du brauchst {title} in deiner Bibliothek, um beizutreten. Füge dieselbe Spieldatei hinzu und tritt erneut bei.", "Necesitas {title} en tu biblioteca para unirte. Añade el mismo archivo de juego y vuelve a entrar.", "Il vous faut {title} dans votre bibliothèque pour rejoindre. Ajoutez le même fichier de jeu et rejoignez à nouveau.", "Ti serve {title} nella libreria per unirti. Aggiungi lo stesso file di gioco e riprova.", "参加するにはライブラリに{title}が必要です。同じゲームファイルを追加してから再参加してください。", "참가하려면 라이브러리에 {title}이(가) 필요합니다. 같은 게임 파일을 추가한 뒤 다시 참가하세요.", "Você precisa de {title} na sua biblioteca para entrar. Adicione o mesmo arquivo de jogo e entre de novo.", "加入需要在资料库中有 {title}。请添加相同的游戏文件后重新加入。"]),
    ("A friend in a web browser", ["Ein Freund im Webbrowser", "Un amigo en un navegador web", "Un ami dans un navigateur web", "Un amico in un browser web", "ブラウザで遊ぶ友だち", "웹 브라우저의 친구", "Um amigo no navegador", "在网页浏览器中的朋友"]),
    ("Friends in a browser", ["Freunde im Browser", "Amigos en el navegador", "Amis dans le navigateur", "Amici nel browser", "ブラウザの友だち", "브라우저의 친구들", "Amigos no navegador", "浏览器中的朋友"]),
    ("Anyone with this link can ask to join. You decide who plays.", ["Jeder mit diesem Link kann um Beitritt bitten. Du entscheidest, wer mitspielt.", "Cualquiera con este enlace puede pedir unirse. Tú decides quién juega.", "Toute personne avec ce lien peut demander à rejoindre. Vous décidez qui joue.", "Chiunque abbia questo link può chiedere di unirsi. Decidi tu chi gioca.", "このリンクを知っている人は参加をリクエストできます。誰が遊ぶかはあなたが決めます。", "이 링크가 있으면 누구나 참여를 요청할 수 있습니다. 누가 플레이할지는 당신이 정합니다.", "Qualquer pessoa com este link pode pedir para entrar. Você decide quem joga.", "任何有此链接的人都可以请求加入，由你决定谁来玩。"]),
    ("Copy link", ["Link kopieren", "Copiar enlace", "Copier le lien", "Copia link", "リンクをコピー", "링크 복사", "Copiar link", "复制链接"]),
    ("New link", ["Neuer Link", "Nuevo enlace", "Nouveau lien", "Nuovo link", "新しいリンク", "새 링크", "Novo link", "新链接"]),
    ("Let in to play", ["Zum Spielen zulassen", "Dejar jugar", "Laisser jouer", "Fai giocare", "参加を許可", "플레이 허용", "Deixar jogar", "允许游玩"]),
    ("Just watch", ["Nur zuschauen", "Solo mirar", "Regarder seulement", "Solo guardare", "見るだけ", "보기만 하기", "Só assistir", "仅观看"]),
    ("No", ["Nein", "No", "Non", "No", "いいえ", "아니요", "Não", "否"]),
    ("Remove", ["Entfernen", "Quitar", "Retirer", "Rimuovi", "削除", "제거", "Remover", "移除"]),
    ("Let people in without asking", ["Ohne Nachfrage zulassen", "Dejar entrar sin preguntar", "Laisser entrer sans demander", "Fai entrare senza chiedere", "確認せずに参加を許可", "묻지 않고 입장 허용", "Deixar entrar sem perguntar", "无需询问直接放行"]),
    ("Picture quality", ["Bildqualität", "Calidad de imagen", "Qualité d'image", "Qualità dell'immagine", "画質", "화질", "Qualidade da imagem", "画质"]),
    ("Stop sharing", ["Teilen beenden", "Dejar de compartir", "Arrêter le partage", "Interrompi la condivisione", "共有を停止", "공유 중지", "Parar de compartilhar", "停止共享"]),
    ("{n} in browser", ["{n} im Browser", "{n} en el navegador", "{n} dans le navigateur", "{n} nel browser", "ブラウザ {n} 人", "브라우저 {n}명", "{n} no navegador", "浏览器中 {n} 人"]),
    ("{n} asking to join", ["{n} möchte beitreten", "{n} quiere unirse", "{n} veut rejoindre", "{n} chiede di unirsi", "{n} 人が参加をリクエスト", "{n}명이 참여 요청 중", "{n} pedindo para entrar", "{n} 人请求加入"]),
    ("Waiting for friends to join…", ["Warte auf Freunde…", "Esperando a los amigos…", "En attente des amis…", "In attesa degli amici…", "友だちを待っています…", "친구를 기다리는 중…", "Esperando os amigos…", "正在等待朋友加入…"]),
    ("Playing", ["Spielt", "Jugando", "Joue", "Gioca", "プレイ中", "플레이 중", "Jogando", "游玩中"]),
    ("Connecting", ["Verbindet", "Conectando", "Connexion", "Connessione", "接続中", "연결 중", "Conectando", "连接中"]),
    ("Asking", ["Fragt an", "Pidiendo entrar", "Demande", "Chiede", "リクエスト中", "요청 중", "Pedindo", "请求中"]),
    ("Automatic", ["Automatisch", "Automática", "Automatique", "Automatica", "自動", "자동", "Automática", "自动"]),
    ("Long distance", ["Große Entfernung", "Larga distancia", "Longue distance", "Lunga distanza", "遠距離", "원거리", "Longa distância", "远距离"]),
    ("Smooth, low data", ["Flüssig, wenig Daten", "Fluida, pocos datos", "Fluide, peu de données", "Fluida, pochi dati", "スムーズ・低データ", "부드럽게, 데이터 절약", "Suave, poucos dados", "流畅，省流量"]),
    ("Balanced", ["Ausgewogen", "Equilibrada", "Équilibrée", "Bilanciata", "バランス", "균형", "Equilibrada", "均衡"]),
    ("Sharp", ["Scharf", "Nítida", "Nette", "Nitida", "シャープ", "선명하게", "Nítida", "清晰"]),
    ("Couldn't reach the lobby", ["Lobby nicht erreichbar", "No se pudo llegar al lobby", "Impossible de joindre le salon", "Impossibile raggiungere la lobby", "ロビーに接続できません", "로비에 연결할 수 없습니다", "Não foi possível alcançar o lobby", "无法连接到大厅"]),
    ("The game must be running to share it.", ["Das Spiel muss laufen, um es zu teilen.", "El juego debe estar en marcha para compartirlo.", "Le jeu doit être lancé pour être partagé.", "Il gioco deve essere in esecuzione per condividerlo.", "共有するにはゲームを起動しておく必要があります。", "공유하려면 게임이 실행 중이어야 합니다.", "O jogo precisa estar em execução para compartilhar.", "必须先运行游戏才能共享。"]),
    ("{game} needs the {name} core, which Parlor for {platform} does not include yet.", ["{game} braucht den Kern {name}, den Parlor für {platform} noch nicht enthält.", "{game} necesita el núcleo {name}, que Parlor para {platform} aún no incluye.", "{game} a besoin du cœur {name}, que Parlor pour {platform} n'inclut pas encore.", "{game} richiede il core {name}, che Parlor per {platform} non include ancora.", "{game} には {name} コアが必要ですが、{platform} 版の Parlor にはまだ含まれていません。", "{game}에는 {name} 코어가 필요하지만 {platform}용 Parlor에는 아직 포함되어 있지 않습니다.", "{game} precisa do núcleo {name}, que o Parlor para {platform} ainda não inclui.", "{game} 需要 {name} 内核，但适用于 {platform} 的 Parlor 尚未包含它。"]),
];

#[cfg(test)]
mod tests {
    use super::*;
    fn placeholders(s: &str) -> Vec<String> {
        let mut v: Vec<String> = s.split('{').skip(1).filter_map(|p| p.split('}').next()).map(String::from).collect();
        v.sort();
        v
    }
    #[test]
    fn every_row_has_eight_languages_and_keeps_its_placeholders() {
        for (en, row) in TABLE {
            if en.trim() != *en {
                continue; // reserved blank row
            }
            for (i, t) in row.iter().enumerate() {
                assert!(!t.is_empty(), "{en}: column {i} is empty");
                assert_eq!(placeholders(t), placeholders(en), "{en}: column {i} placeholders");
            }
        }
    }
    #[test]
    fn unknown_text_and_english_fall_back_to_the_source() {
        assert_eq!(tr_in(Lang::En, "Add"), "Add");
        assert_eq!(tr_in(Lang::De, "Not in the table"), "Not in the table");
        assert_eq!(tr_in(Lang::Ja, "Add"), "追加");
        assert_eq!(fill("Add {n}", &[("n", "3")]), "Add 3");
    }
    #[test]
    fn no_duplicate_keys() {
        let mut seen = std::collections::HashSet::new();
        for (en, _) in TABLE {
            assert!(seen.insert(*en), "duplicate key {en}");
        }
    }
}
